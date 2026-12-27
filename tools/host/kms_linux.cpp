// Only install/remove run under pkexec. The payload is streamed by the user
// process because a root process may not be able to read an AppImage mount.
#include <glib.h>
#include <fcntl.h>
#include <sys/acl.h>
#include <sys/capability.h>
#include <sys/file.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cerrno>
#include <charconv>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string_view>

namespace fs = std::filesystem;
namespace {
struct Component {
    const char *name;
    size_t size;
    const char *digest;
};
#include "kms_files.h"

const fs::path base = "/opt/sm-remote-kms";
constexpr auto host = "usr/bin/sunshine";
constexpr int missing = 10, outdated = 11, unsupported = 12, corrupt = 13;

void require(bool ok, const char *message) {
    if (!ok) throw std::runtime_error(message);
}

// Never follow a user-controlled path while privileged, even for removal.
bool trusted_directory(const fs::path &dir) {
    struct stat st{};
    if (lstat(dir.c_str(), &st) != 0) {
        require(errno == ENOENT, "Cannot inspect KMS installation");
        return false;
    }
    require(S_ISDIR(st.st_mode) && st.st_uid == 0 && !(st.st_mode & 0022),
            "Unsafe KMS installation directory");
    return true;
}

bool usable_mount(const fs::path &dir) {
    struct statvfs info{};
    return statvfs(dir.c_str(), &info) == 0 && !(info.f_flag & (ST_NOSUID | ST_NOEXEC));
}

bool has_grant(const fs::path &binary) {
    cap_t caps = cap_get_file(binary.c_str());
    if (!caps) return false;
    cap_t expected = cap_from_text("cap_sys_admin+p");
    bool granted = expected && cap_compare(caps, expected) == 0;
    if (expected) cap_free(expected);
    cap_free(caps);
    return granted;
}

int installation_status(const fs::path &target) {
    if (!trusted_directory(base.parent_path()) || !trusted_directory(base) ||
        !trusted_directory(target)) return missing;
    std::string installed;
    std::ifstream(target / "manifest.sha256") >> installed;
    if (installed != version || !trusted_directory(target / "usr") ||
        !trusted_directory(target / "usr/bin") || !trusted_directory(target / "usr/lib")) return outdated;
    for (const auto &part : components) {
        struct stat st{};
        if (lstat((target / part.name).c_str(), &st) != 0 || !S_ISREG(st.st_mode) ||
            st.st_uid != 0 || (st.st_mode & 06022) || st.st_size != static_cast<off_t>(part.size))
            return outdated;
    }
    const auto binary = target / host;
    if (access(binary.c_str(), X_OK) || !has_grant(binary)) return outdated;
    if (!usable_mount(target) || cap_get_bound(CAP_SYS_ADMIN) != 1 ||
        prctl(PR_GET_NO_NEW_PRIVS, 0, 0, 0, 0) != 0) return unsupported;
    std::cout << target.string() << '\n';
    return 0;
}

bool unpack(const fs::path &stage) {
    std::array<char, 65536> buffer;
    std::unique_ptr<GChecksum, decltype(&g_checksum_free)> sha(g_checksum_new(G_CHECKSUM_SHA256), g_checksum_free);
    for (const auto &part : components) {
        const auto dest = stage / part.name;
        fs::create_directories(dest.parent_path());
        std::ofstream file;
        file.exceptions(std::ios::badbit | std::ios::failbit);
        file.open(dest, std::ios::binary);
        g_checksum_reset(sha.get());
        for (size_t left = part.size; left;) {
            const auto length = std::min(left, buffer.size());
            if (!std::cin.read(buffer.data(), length)) return false;
            g_checksum_update(sha.get(), reinterpret_cast<const guchar *>(buffer.data()), length);
            file.write(buffer.data(), length);
            left -= length;
        }
        file.close();
        if (std::string_view(g_checksum_get_string(sha.get())) != part.digest) return false;
    }
    return std::cin.peek() == EOF && !std::cin.bad();
}

void grant(const fs::path &stage, const fs::path &target, uid_t uid) {
    // glibc ignores LD_LIBRARY_PATH and untrusted $ORIGIN for a file-capability
    // executable. Change only the reserved RUNPATH in our verified private copy.
    const auto binary = stage / host;
    const auto libs = (target / "usr/lib").string();
    require(libs.size() < library_capacity, "Library path too long");
    std::fstream elf;
    elf.exceptions(std::ios::badbit | std::ios::failbit);
    elf.open(binary, std::ios::binary | std::ios::in | std::ios::out);
    elf.seekp(library_offset);
    elf.write(libs.c_str(), libs.size() + 1);
    elf.close();
    std::ofstream stamp;
    stamp.exceptions(std::ios::badbit | std::ios::failbit);
    stamp.open(stage / "manifest.sha256");
    stamp << version << '\n';
    stamp.close();
    // Limit both traversal and execution to the account identified by polkit.
    auto text = "u::r-x,u:" + std::to_string(uid) + ":r-x,g::---,m::r-x,o::---";
    acl_t acl = acl_from_text(text.c_str());
    require(acl != nullptr, "Cannot prepare KMS access list");
    int result = acl_set_file(binary.c_str(), ACL_TYPE_ACCESS, acl);
    acl_free(acl);
    require(result == 0, "Cannot restrict KMS execution to this account");
    cap_t caps = cap_from_text("cap_sys_admin+p");
    require(caps != nullptr, "Cannot prepare KMS permission");
    result = cap_set_file(binary.c_str(), caps);
    cap_free(caps);
    require(result == 0 && has_grant(binary), "Cannot set KMS permission");

    text = "u::rwx,u:" + std::to_string(uid) + ":r-x,g::---,m::r-x,o::---";
    acl = acl_from_text(text.c_str());
    require(acl != nullptr, "Cannot prepare KMS access list");
    result = acl_set_file(stage.c_str(), ACL_TYPE_ACCESS, acl);
    acl_free(acl);
    require(result == 0, "Cannot restrict KMS access to this account");
}

int change(bool install) {
    const char *owner = getenv("PKEXEC_UID");
    require(getuid() == 0 && owner, "System authorization required");
    uid_t uid{};
    const auto end = owner + strlen(owner);
    auto parsed = std::from_chars(owner, end, uid);
    require(parsed.ec == std::errc{} && parsed.ptr == end && uid != static_cast<uid_t>(-1), "Invalid caller");
    const auto target = base / std::to_string(uid);
    umask(0022);
    for (const auto &dir : {base.parent_path(), base}) {
        if (!trusted_directory(dir)) {
            if (!install) return 0;
            require(mkdir(dir.c_str(), 0755) == 0, "Cannot create KMS directory");
        }
    }
    // The process owns the lock until exit, including rollback and cleanup.
    const int lock = open(base.c_str(), O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    require(lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0, "KMS installer is busy");
    const bool existing = trusted_directory(target);
    if (existing) require(fs::is_regular_file(fs::symlink_status(target / "manifest.sha256")),
                          "Unknown installation directory");
    if (!install && !existing) return 0;
    if (install && !usable_mount(base)) return unsupported;
    // Neither a prepared executable nor a replaced one is reachable outside
    // the atomic rename, even if the installer is interrupted during cleanup.
    auto scratch = (base / ".install-XXXXXX").string();
    require(mkdtemp(scratch.data()) != nullptr, "Cannot stage KMS installation");
    const fs::path private_dir = scratch;
    const auto stage = private_dir / "runtime";
    struct Cleanup {
        const fs::path &path;
        ~Cleanup() { std::error_code ec; fs::remove_all(path, ec); }
    } cleanup{private_dir};
    if (!install) {
        fs::rename(target, stage);
        return 0;
    }
    require(acl_delete_def_file(private_dir.c_str()) == 0, "Cannot clear inherited access list");
    fs::create_directory(stage);
    std::cout << "ready" << std::endl;
    if (!unpack(stage)) return corrupt;
    grant(stage, target, uid);
    require(renameat2(AT_FDCWD, stage.c_str(), AT_FDCWD, target.c_str(),
                      existing ? RENAME_EXCHANGE : RENAME_NOREPLACE) == 0,
            "Cannot publish KMS installation");
    return 0;
}
} // namespace

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    const std::string_view action(argv[1]);
    try {
        if (action == "status") return installation_status(base / std::to_string(getuid()));
        if (action == "files") {
            for (const auto &part : components) std::cout << part.name << '\n';
            return 0;
        }
        if (action == "install-sm-remote-kms") return change(true);
        if (action == "remove-sm-remote-kms") return change(false);
        return 2;
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
