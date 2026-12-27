#ifndef RUNNER_INCOMING_FILES_H_
#define RUNNER_INCOMING_FILES_H_

#include <flutter_linux/flutter_linux.h>

// Lets files dragged from other apps be dropped on |view| (#738), and
// tells what the clipboard holds for a paste (#739). It lives as long as the
// view.
void incoming_files_attach(FlView* view);

#endif  // RUNNER_INCOMING_FILES_H_
