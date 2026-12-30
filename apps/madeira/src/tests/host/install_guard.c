#include <assert.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>
#include "../../build/wineserver/install_guard.h"
int main(void)
{
    char temp[] = "/tmp/madeira-protect.XXXXXX";
    assert(mkdtemp(temp) && chdir(temp) == 0);
    assert(mkdir("MadeiraSteam",0700)==0 && mkdir("MadeiraSteam/steamapps",0700)==0);
    assert(symlink("MadeiraSteam/steamapps","alias")==0);
    int fd = open("alias/appmanifest_3489700.acf", O_CREAT|O_RDWR,0600);
    assert(fd>=0 && install_guard_fd(fd) && install_guard_existing("./alias/../steamapps/appmanifest_3489700.acf"));
    assert(install_guard_fd(-1) && install_guard_path(NULL) && install_guard_path("relative"));
    assert(install_guard_path("/c/FEVERAPPS/sky/Sky.exe"));
    assert(install_guard_path("/D/SteamApps/common/StellarBlade/game.pak"));
    assert(install_guard_path("/c/MadeiraRecovery/common"));
    assert(!install_guard_path("/c/steamapps2/common") && !install_guard_path("/c/users/mobile/AppData/Temp/file"));
    assert(!install_guard_fd(open(".",O_RDONLY)));
    assert(install_guard_delete(fd));
    assert(install_guard_scratch("/x/steamapps/appmanifest_12.acf.419.tmp"));
    assert(!install_guard_scratch("/x/steamapps/common/appmanifest_12.acf.419.tmp"));
    assert(!install_guard_scratch("/x/steamapps/appmanifest_12.acf"));
    assert(!install_guard_scratch("/x/steamapps/appmanifest_12.acf.419.tmp.bak"));
    assert(install_guard_truncate(fd) && install_guard_truncate(-1));
    assert(!sky_preferences_path("/c/FeverApps/sky/preferences.sav"));
    assert(!sky_preferences_path("/c/MadeiraRecovery/Documents/wine/drive_c/FeverApps/sky/data/ThatGameCompany/com.netease.sky/preferences.sav"));
    assert(!sky_preferences_path("/c/Documents/wine/drive_c/FeverApps/sky/data/ThatGameCompany/com.netease.sky/profile.sav"));
    assert(!mkdir("Documents",0700) && !chdir("Documents") && !mkdir("wine",0700) && !chdir("wine"));
    assert(!mkdir("drive_c",0700) && !chdir("drive_c") && !mkdir("FeverApps",0700) && !chdir("FeverApps"));
    assert(!mkdir("sky",0700) && !chdir("sky") && !mkdir("data",0700) && !chdir("data"));
    assert(!mkdir("ThatGameCompany",0700) && !chdir("ThatGameCompany"));
    assert(!mkdir("com.netease.sky",0700) && !chdir("com.netease.sky"));
    int prefs = open("preferences.sav",O_CREAT|O_RDWR,0600);
    assert(prefs>=0 && !install_guard_truncate(prefs) && install_guard_delete(prefs));
    assert(!link("preferences.sav","copy") && install_guard_truncate(prefs));
    close(prefs);
    close(fd);
    puts("PASS managed paths, real fd, symlink, case, boundaries, bad paths, ordinary temp");
}
