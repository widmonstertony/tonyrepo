#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef TL_LOCK_PATH
#define TL_LOCK_PATH "/var/jb/var/lib/com.codex.thermallight-autoload.lock"
#endif
#ifndef TL_SHELL_PATH
#define TL_SHELL_PATH "/var/jb/bin/sh"
#endif
#ifndef TL_LOADER_PATH
#define TL_LOADER_PATH "/var/jb/usr/libexec/thermallight-autoload"
#endif

int main(void) {
    // Keep this file on disk. Its open descriptor owns the lock until the
    // loader and its children exit, including after a forced termination.
    int fd = open(TL_LOCK_PATH, O_CREAT | O_RDWR | O_NOFOLLOW, 0600);
    if (fd < 0) {
        perror("Open ThermalLight loader lock");
        return 20;
    }
    struct stat info;
    if (fstat(fd, &info) != 0 || !S_ISREG(info.st_mode) || info.st_uid != geteuid()) {
        fputs("Unexpected ThermalLight loader lock file\n", stderr);
        return 20;
    }
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        if (errno == EWOULDBLOCK) return 0;
        perror("Acquire ThermalLight loader lock");
        return 20;
    }
    // Open without O_CLOEXEC so the same lock survives the shell exec.
    char *const args[] = {TL_SHELL_PATH, TL_LOADER_PATH, NULL};
    execv(args[0], args);
    perror("Start ThermalLight loader");
    return 20;
}
