#pragma once
#include "machine.h"
#include "web.h"

/// Keeps the dial pad showing what the app wants, and passes on its keys. Copes with it coming and going.
void start_pad(softkey::App &app, Board &board, softkey::Web &web);
