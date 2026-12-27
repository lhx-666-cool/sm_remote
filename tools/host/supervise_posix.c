// SM Remote launcher. Dart owns the write end of stdin; EOF also covers app crashes.
#ifdef __linux__
#define _GNU_SOURCE
#endif
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/prctl.h>
#include <sys/syscall.h>

// Executing a file with capabilities clears PDEATHSIG. Watch the supervisor
// and Sunshine by identity so a forced launcher exit cannot orphan a host or
// signal a recycled PID. The watcher exits as soon as either process dies.
static int watch_kms_host(pid_t supervisor) {
    int owner = syscall(SYS_pidfd_open, supervisor, 0);
    int host = syscall(SYS_pidfd_open, getpid(), 0);
    if (owner < 0 || host < 0 || getppid() != supervisor) return -1;
    pid_t watcher = fork();
    if (watcher == 0) {
        close(STDIN_FILENO);
        close(STDOUT_FILENO);
        close(STDERR_FILENO);
        struct pollfd fds[] = {{owner, POLLIN, 0}, {host, POLLIN, 0}};
        while (poll(fds, 2, -1) < 0 && errno == EINTR) { }
        if (!fds[1].revents) syscall(SYS_pidfd_send_signal, host, SIGKILL, NULL, 0);
        _exit(0);
    }
    close(owner);
    close(host);
    return watcher < 0 ? -1 : 0;
}
#endif

static volatile sig_atomic_t stopping;

static void stop(int signal_number) {
    (void) signal_number;
    stopping = 1;
}

int main(int argc, char **argv) {
    if (argc < 2) return 2;

    struct sigaction action = {.sa_handler = stop};
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGTERM, &action, NULL) < 0 || sigaction(SIGINT, &action, NULL) < 0)
        return 1;
    umask(0077);

    const pid_t supervisor = getpid();
    const pid_t child = fork();
    if (child < 0) {
        perror("fork Sunshine");
        return 1;
    }
    if (!child) {
#ifdef __linux__
        // If the supervisor itself is forcibly killed, Sunshine still exits.
        if (prctl(PR_SET_PDEATHSIG, SIGKILL) < 0 || getppid() != supervisor)
            _exit(126);
        if (strcmp(argv[1], "--kms") == 0) {
            if (argc != 3 || watch_kms_host(supervisor) < 0) {
                fputs("Fatal: KMS requires Linux pidfd support\n", stderr);
                _exit(126);
            }
            ++argv;
        }
#else
        (void) supervisor;
#endif
        if (setpgid(0, 0) < 0) _exit(126);
        const int input = open("/dev/null", O_RDONLY);
        if (input < 0 || dup2(input, STDIN_FILENO) < 0) _exit(126);
        if (input != STDIN_FILENO) close(input);
        execv(argv[1], argv + 1);
        perror("execute Sunshine");
        _exit(126);
    }
    // Also establish the group in the parent before it can signal it.
    setpgid(child, child);

    int status;
    struct pollfd owner = {.fd = STDIN_FILENO, .events = POLLIN};
    while (!stopping) {
        const pid_t result = waitpid(child, &status, WNOHANG);
        if (result == child)
            return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
        if (result < 0 && errno != EINTR) return 1;
        // Dart never sends data. Any stdin event requests shutdown.
        const int ready = poll(&owner, 1, 100);
        if (ready > 0 || (ready < 0 && errno != EINTR)) break;
    }

    kill(-child, SIGTERM);
    for (int attempt = 0; attempt < 50; ++attempt) {
        const pid_t result = waitpid(child, &status, WNOHANG);
        if (result == child || (result < 0 && errno != EINTR)) return 0;
        poll(NULL, 0, 100);
    }
    kill(-child, SIGKILL);
    while (waitpid(child, &status, 0) < 0 && errno == EINTR) { }
    return 0;
}
