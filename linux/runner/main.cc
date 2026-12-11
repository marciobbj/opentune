#include <cstdio>
#include <unistd.h>

#include "my_application.h"

int main(int argc, char** argv) {
  int status = 0;
  {
    g_autoptr(MyApplication) app = my_application_new();
    status = g_application_run(G_APPLICATION(app), argc, argv);
  }
  // Dart/GTK/Flutter shutdown has already completed and flushed SQLite,
  // SharedPreferences, and single-instance locks. Exit directly via _exit() to
  // bypass buggy third-party atexit() handlers (e.g. libEGL_nvidia on Linux)
  // and stray libmpv threads kept alive by media_kit's 5s delayed destroy.
  std::fflush(nullptr);
  _exit(status);
}
