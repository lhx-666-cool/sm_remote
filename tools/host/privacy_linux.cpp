// Change only the scan-out color transform, never the captured desktop.
// A separate process owns the saved state so a crashed Flutter app releases it.
#include <X11/Xlib.h>
#include <X11/extensions/Xrandr.h>
#include <glib.h>
#include <lcms2.h>
#include <poll.h>
#include <signal.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sstream>
#include <string>
#include <vector>

static bool ownerClosed(int timeout) {
    pollfd owner{STDIN_FILENO, POLLIN, 0};
    int result;
    do {
        result = poll(&owner, 1, timeout);
    } while (result < 0 && errno == EINTR);
    return result != 0;
}

static bool xError = false;
static int onError(Display *, XErrorEvent *) {
    xError = true;
    return 0;
}

struct Ramp {
    RRCrtc crtc;
    XRRCrtcGamma *saved;
};

static bool black(Display *display, const Ramp &ramp) {
    auto *gamma = XRRGetCrtcGamma(display, ramp.crtc);
    if (!gamma) return false;
    bool ok = gamma->size == ramp.saved->size;
    for (int i = 0; ok && i < gamma->size; ++i)
        ok = !gamma->red[i] && !gamma->green[i] && !gamma->blue[i];
    XRRFreeGamma(gamma);
    return ok;
}

static int x11() {
    Display *display = XOpenDisplay(nullptr);
    if (!display) return 1;
    XSetErrorHandler(onError);
    std::vector<Ramp> ramps;
    for (int s = 0; s < ScreenCount(display); ++s) {
        const auto root = RootWindow(display, s);
        XRRSelectInput(display, root, RRScreenChangeNotifyMask | RRCrtcChangeNotifyMask);
        auto *resources = XRRGetScreenResourcesCurrent(display, root);
        if (!resources) return 1;
        for (int i = 0; i < resources->ncrtc; ++i) {
            const auto crtc = resources->crtcs[i];
            auto *info = XRRGetCrtcInfo(display, resources, crtc);
            if (!info) return 1;
            bool active = info->mode != None && info->noutput;
            XRRFreeCrtcInfo(info);
            if (!active) continue;
            auto *saved = XRRGetCrtcGamma(display, crtc);
            if (!saved || saved->size < 2) return 1;
            ramps.push_back({crtc, saved});
        }
        XRRFreeScreenResources(resources);
    }
    if (xError || ramps.empty()) return 1;
    for (const auto &ramp : ramps) {
        auto *zero = XRRAllocGamma(ramp.saved->size);
        if (!zero) { xError = true; break; }
        for (int i = 0; i < zero->size; ++i)
            zero->red[i] = zero->green[i] = zero->blue[i] = 0;
        XRRSetCrtcGamma(display, ramp.crtc, zero);
        XRRFreeGamma(zero);
    }
    auto masked = [&] {
        return std::all_of(ramps.begin(), ramps.end(), [&](const Ramp &r) {
            return black(display, r);
        }) && !xError && !XPending(display);
    };
    bool ok = masked();
    if (ok) {
        puts("OK");
        fflush(stdout);
        while (!ownerClosed(1000)) {
            if (!masked()) { ok = false; break; }
        }
    }
    for (const auto &ramp : ramps) {
        XRRSetCrtcGamma(display, ramp.crtc, ramp.saved);
        XRRFreeGamma(ramp.saved);
    }
    XSync(display, False);
    XCloseDisplay(display);
    return ok && !xError ? 0 : 1;
}

// On KWin, Xwayland's gamma ramps do not control the physical displays.
// A temporary SDR profile with a zero video-card LUT is applied after capture.
struct Output {
    std::string name, path, source;
    bool enabled = false, hdr = false;
};

static bool kscreen(std::vector<std::string> args, std::string *out = nullptr) {
    std::vector<char *> argv{const_cast<char *>("kscreen-doctor")};
    for (auto &arg : args) argv.push_back(arg.data());
    argv.push_back(nullptr);
    char *text = nullptr;
    int status = 0;
    bool ok = g_spawn_sync(nullptr, argv.data(), nullptr, G_SPAWN_SEARCH_PATH,
                           nullptr, nullptr, &text, nullptr, &status, nullptr) && status == 0;
    if (out && text) *out = text;
    g_free(text);
    return ok;
}

static std::vector<Output> displays() {
    std::string text;
    if (!kscreen({"-o"}, &text)) return {};
    std::istringstream lines(text);
    std::string line;
    std::vector<Output> outputs;
    while (std::getline(lines, line)) {
        if (line.rfind("Output: ", 0) == 0) {
            std::istringstream header(line.substr(8));
            int id;
            outputs.emplace_back();
            if (!(header >> id >> outputs.back().name)) return {};
        } else if (!outputs.empty()) {
            auto &o = outputs.back();
            if (line == "\tenabled") o.enabled = true;
            if (line == "\tHDR: enabled") o.hdr = true;
            if (line.rfind("\tICC profile: ", 0) == 0) o.path = line.substr(14);
            if (line.rfind("\tColor profile source: ", 0) == 0) o.source = line.substr(23);
        }
    }
    outputs.erase(std::remove_if(outputs.begin(), outputs.end(), [](const Output &o) {
        return !o.enabled;
    }), outputs.end());
    for (auto &o : outputs) {
        if (o.hdr || o.path.empty() || o.path == "incapable" ||
            (o.source != "ICC" && o.source != "sRGB" && o.source != "EDID")) return {};
        if (o.path == "none") o.path.clear();
    }
    return outputs;
}

static bool createProfile(const char *path) {
    cmsHPROFILE profile = cmsCreate_sRGBProfile();
    if (!profile) return false;
    cmsUInt16Number zero[256]{};
    auto *curve = cmsBuildTabulatedToneCurve16(nullptr, 256, zero);
    cmsToneCurve *curves[] = {curve, curve, curve};
    bool ok = curve && cmsWriteTag(profile, cmsSigVcgtTag, curves) &&
              cmsSaveProfileToFile(profile, path);
    if (curve) cmsFreeToneCurve(curve);
    cmsCloseProfile(profile);
    return ok;
}

static int kde() {
    const auto saved = displays();
    if (saved.empty()) return 1;
    char *path = nullptr;
    int fd = g_file_open_tmp("sm-privacy-XXXXXX", &path, nullptr);
    if (fd < 0) return 1;
    close(fd);
    bool ok = createProfile(path);
    if (ok) {
        std::vector<std::string> apply;
        for (const auto &o : saved) {
            apply.push_back("output." + o.name + ".iccprofile." + path);
            apply.push_back("output." + o.name + ".colorProfileSource.ICC");
        }
        auto masked = [&] {
            const auto current = displays();
            return current.size() == saved.size() &&
                   std::all_of(current.begin(), current.end(), [&](const Output &o) {
                       return o.path == path && o.source == "ICC";
                   });
        };
        ok = kscreen(apply) && masked();
        if (ok) {
            puts("OK");
            fflush(stdout);
            while (!ownerClosed(3000)) {
                if (!masked()) { ok = false; break; }
            }
        }
        // A removed monitor must not prevent us from restoring the others.
        for (const auto &o : saved) {
            if (!kscreen({"output." + o.name + ".iccprofile." + o.path,
                          "output." + o.name + ".colorProfileSource." + o.source})) ok = false;
        }
    }
    unlink(path);
    g_free(path);
    return ok ? 0 : 1;
}

int main() {
    signal(SIGPIPE, SIG_IGN);
    const char *session = getenv("XDG_SESSION_TYPE");
    if (getenv("WAYLAND_DISPLAY") || (session && !strcmp(session, "wayland"))) {
        return kde();
    }
    return x11();
}
