// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

#import <Foundation/Foundation.h>
#import <dlfcn.h>
// Prints the title of the current track, a line break, and the bytes of its cover.
// Loaded into /usr/bin/perl, because macOS answers now-playing questions only to its own programs.
__attribute__((visibility("default"))) void snegir_artwork(void *a, void *b) {
    @autoreleasepool {
        void *lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        void (*get)(dispatch_queue_t, void (^)(CFDictionaryRef)) = lib ? dlsym(lib, "MRMediaRemoteGetNowPlayingInfo") : NULL;
        if (!get) return;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        get(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(CFDictionaryRef d) {
            NSDictionary *info = (__bridge NSDictionary *)d;
            id title = info[@"kMRMediaRemoteNowPlayingInfoTitle"], art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
            if ([title isKindOfClass:NSString.class] && [art isKindOfClass:NSData.class] && [art length] < 20000000) {
                NSString *line = [[title stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByAppendingString:@"\n"];
                NSData *head = [line dataUsingEncoding:NSUTF8StringEncoding];
                fwrite(head.bytes, 1, head.length, stdout);
                fwrite([art bytes], 1, [art length], stdout);
                fflush(stdout);
            }
            dispatch_semaphore_signal(done);
        });
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    }
}
