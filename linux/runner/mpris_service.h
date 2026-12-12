#ifndef RUNNER_MPRIS_SERVICE_H_
#define RUNNER_MPRIS_SERVICE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

typedef struct _MprisService MprisService;

// Creates and registers the MPRIS2 D-Bus service (`org.mpris.MediaPlayer2.opentune`)
// and its Flutter MethodChannel (`opentune/mpris`).
MprisService* mpris_service_new(FlView* view, GtkWindow* window);

// Unregisters D-Bus objects, releases the bus name, and frees all resources.
void mpris_service_free(MprisService* service);

#endif  // RUNNER_MPRIS_SERVICE_H_
