#ifndef RUNNER_ARDOISE_VIEW_H_
#define RUNNER_ARDOISE_VIEW_H_

#include <flutter_linux/flutter_linux.h>

// Atlas: the teacher's board on Linux, where webview_flutter does not exist.
//
// Puts [view] in [window] with room above it for a web view, which the Dart
// side (lib/atlas/prof/ardoise_linux.dart) places over its tab through the
// "ardoise/web" channel.
void ardoise_view_setup(GtkWindow* window, FlView* view);

#endif  // RUNNER_ARDOISE_VIEW_H_
