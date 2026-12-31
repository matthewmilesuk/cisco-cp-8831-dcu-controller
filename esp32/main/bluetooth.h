// Setting up Wi-Fi from a phone app over Bluetooth, in the way that Espressif's own apps already know.
// What is sent is locked with the code on the dial pad's screen. See docs/bluetooth.md.
#pragma once
#include <functional>
#include <string>

#include "app.h"

/// Both return at once, and are done in order. What happened goes to the app's Network.
void open_bluetooth(softkey::App &app, const std::string &name, const std::string &code);
void close_bluetooth(std::function<void()> done);       // done() is on the app's own thread
