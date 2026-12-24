// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

#include "CSystem.h"
#include <dlfcn.h>
#include <CoreFoundation/CoreFoundation.h>

typedef void *Device;
typedef int (*FrameCallback)(Device, SNTouch *, int, double, int);

static CFArrayRef devices;
static SNTouchHandler current;

static void *multitouch(const char *name) {
    static void *lib;
    if (!lib) lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    return lib ? dlsym(lib, name) : NULL;
}

static int onFrame(Device device, SNTouch *touches, int count, double time, int frame) {
    if (current) current(touches, count);
    return 0;
}

int SNTouchStart(SNTouchHandler handler) {
    SNTouchStop();
    CFArrayRef (*list)(void) = multitouch("MTDeviceCreateList");
    void (*reg)(Device, FrameCallback) = multitouch("MTRegisterContactFrameCallback");
    int (*start)(Device, int) = multitouch("MTDeviceStart");
    if (!list || !reg || !start) return 0;
    devices = list();
    if (!devices) return 0;
    current = handler;
    CFIndex count = CFArrayGetCount(devices);
    for (CFIndex i = 0; i < count; i++) {
        Device d = (Device)CFArrayGetValueAtIndex(devices, i);
        reg(d, onFrame);
        start(d, 0);
    }
    return (int)count;
}

void SNTouchStop(void) {
    current = NULL;
    if (!devices) return;
    void (*unreg)(Device, FrameCallback) = multitouch("MTUnregisterContactFrameCallback");
    int (*stop)(Device) = multitouch("MTDeviceStop");
    for (CFIndex i = 0; i < CFArrayGetCount(devices); i++) {
        Device d = (Device)CFArrayGetValueAtIndex(devices, i);
        if (unreg) unreg(d, onFrame);
        if (stop) stop(d);
    }
    CFRelease(devices);
    devices = NULL;
}

static CFMutableArrayRef actuators;

static void openActuators(void) {
    CFArrayRef (*list)(void) = multitouch("MTDeviceCreateList");
    int (*number)(Device, uint64_t *) = multitouch("MTDeviceGetDeviceID");
    CFTypeRef (*create)(uint64_t) = multitouch("MTActuatorCreateFromDeviceID");
    int (*open)(CFTypeRef) = multitouch("MTActuatorOpen");
    if (actuators) CFRelease(actuators);
    actuators = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    CFArrayRef all = list && number && create && open ? list() : NULL;
    if (!all) return;
    for (CFIndex i = 0; i < CFArrayGetCount(all); i++) {
        uint64_t id = 0;
        if (number((Device)CFArrayGetValueAtIndex(all, i), &id) != 0) continue;
        CFTypeRef a = create(id);
        if (!a) continue;
        if (open(a) == 0) CFArrayAppendValue(actuators, a);
        CFRelease(a);
    }
    CFRelease(all);
}

static bool knock(int32_t strength) {
    int (*actuate)(CFTypeRef, int32_t, uint32_t, float, float) = multitouch("MTActuatorActuate");
    bool done = false;
    for (CFIndex i = 0; actuate && actuators && i < CFArrayGetCount(actuators); i++)
        if (actuate(CFArrayGetValueAtIndex(actuators, i), strength, 0, 0, 0) == 0) done = true;
    return done;
}

// Always called from the same queue. After sleep, or with another trackpad, they have to be opened anew.
bool SNTick(int32_t strength) {
    static CFAbsoluteTime tried;
    if (knock(strength)) return true;
    if (CFAbsoluteTimeGetCurrent() - tried < 5) return false;
    tried = CFAbsoluteTimeGetCurrent();
    openActuators();
    return knock(strength);
}

static void *displayServices(const char *name) {
    static void *lib;
    if (!lib) lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW);
    return lib ? dlsym(lib, name) : NULL;
}

static CGDirectDisplayID builtinDisplay(void) {
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    CGGetOnlineDisplayList(16, ids, &n);
    for (uint32_t i = 0; i < n; i++) if (CGDisplayIsBuiltin(ids[i])) return ids[i];
    return CGMainDisplayID();
}

bool SNGetBrightness(float *value) {
    int (*get)(CGDirectDisplayID, float *) = displayServices("DisplayServicesGetBrightness");
    return get && get(builtinDisplay(), value) == 0;
}

bool SNSetBrightness(float value) {
    int (*set)(CGDirectDisplayID, float) = displayServices("DisplayServicesSetBrightness");
    return set && set(builtinDisplay(), value) == 0;
}

bool SNDockNotify(CFStringRef name) {
    int (*send)(CFStringRef, int) = dlsym(RTLD_DEFAULT, "CoreDockSendNotification");
    return send && send(name, 0) == 0;
}
