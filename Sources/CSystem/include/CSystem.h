// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <CoreGraphics/CoreGraphics.h>

// The SDK supplies the actual authorization constants. Neither query asks for access.
CFStringRef SNTargetBundleKey(void) CF_RETURNS_NOT_RETAINED;
CFStringRef SNAllApplications(void) CF_RETURNS_NOT_RETAINED;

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

/// Return addresses of another thread of this program, the innermost first. The thread stands still for some microseconds.
int SNStack(uint32_t thread, uintptr_t low, uintptr_t high, uintptr_t *out, int most);

bool SNGetBrightness(float *value);
bool SNSetBrightness(float value);

/// Mission Control, App Exposé, Show Desktop.
bool SNDockNotify(CFStringRef name);
