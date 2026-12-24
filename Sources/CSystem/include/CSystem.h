// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <CoreGraphics/CoreGraphics.h>

// Layout of a touch as reported by the private MultitouchSupport framework.
typedef struct { float x, y; } SNPoint;
typedef struct { SNPoint position, velocity; } SNVector;
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;
    int32_t state;        // 3 = landing, 4 = touching, 5 = lifting
    int32_t fingerID;
    int32_t handID;
    SNVector normalized;  // 0...1, origin at the bottom left
    float size;
    int32_t unknown1;
    float angle, majorAxis, minorAxis;
    SNVector absolute;
    int32_t unknown2, unknown3;
    float density;
} SNTouch;

typedef void (*SNTouchHandler)(const SNTouch *touches, int count);

/// Starts listening to every trackpad. Returns the number of devices found.
int SNTouchStart(SNTouchHandler handler);
void SNTouchStop(void);

/// One knock of every trackpad that can. False when none did.
bool SNTick(int32_t strength);

bool SNGetBrightness(float *value);
bool SNSetBrightness(float value);

/// Mission Control, App Exposé, Show Desktop.
bool SNDockNotify(CFStringRef name);
