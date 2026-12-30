/* Native Steam owns these paths. Test whole components on the actual open
 * descriptor, even through dosdevices, a relative root handle or a symlink. */
#pragma once
#include <strings.h>
#include <string.h>
#include <stdlib.h>
#include <fcntl.h>
#include <limits.h>
static int install_guard_path(const char *path)
{
    static const char *const parts[] = {"steamapps","MadeiraSteam","FeverApps","MadeiraRecovery"};
    const char *p = path;
    if (!p || *p != '/') return 1;
    while (*p) {
        size_t n, i;
        p += strspn(p,"/");
        n = strcspn(p,"/");
        for (i=0; i<sizeof(parts)/sizeof(parts[0]); ++i)
            if (n == strlen(parts[i]) && !strncasecmp(p,parts[i],n)) return 1;
        p += n;
    }
    return 0;
}
static int install_guard_fd(int fd)
{
    char buf[PATH_MAX];
    return fd < 0 || fcntl(fd,F_GETPATH,buf) < 0 || install_guard_path(buf);
}
static int install_guard_existing(const char *name)
{
    char buf[PATH_MAX];
    return !realpath(name,buf) || install_guard_path(buf);
}

/* Steam cleans up uniquely named scratch files when its manifest update
 * is declined. Only allow the scratch file itself, never a manifest,
 * a backup or a matching name inside a game's directory. */
static int install_guard_scratch(const char *path)
{
    const char *base = strrchr(path, '/'), *p;
    size_t n;
    if (!base || base-path < 10 || strncasecmp(base-10, "/steamapps",10) ||
        strncasecmp(base+1,"appmanifest_",12)) return 0;
    p=base+13;
    n=strspn(p,"0123456789");
    if (!n || strncmp(p+n,".acf.",5)) return 0;
    p+=n+5;
    n=strspn(p,"0123456789");
    return n && !strcmp(p+n,".tmp");
}
static int install_guard_delete(int fd)
{
    char buf[PATH_MAX];
    if (fd < 0 || fcntl(fd,F_GETPATH,buf) < 0) return 1;
    return install_guard_path(buf) && !install_guard_scratch(buf);
}
