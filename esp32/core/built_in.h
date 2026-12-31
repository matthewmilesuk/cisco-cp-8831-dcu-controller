// What comes with the firmware. The other half is made by tools/embed.py.
#pragma once
#include "app.h"
#include "web.h"

namespace softkey {
std::vector<WebFile> web_files();
std::vector<BuiltIn> built_ins();
}
