// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>
#import <pthread.h>
// Watches every program that plays something. Loaded into /usr/bin/perl, because macOS answers
// now-playing questions only to its own programs. Runs until its input is closed.
//   out: [{"id":647,"app":"com.example.player","title":…,"playing":true,…}, …]   whenever something changes
//        {"id":647,"title":…,"art":"base64"}                                      a new cover
//        {"able":true}                                                            first of all: whether it takes orders
//        {"id":647,"sent":true}                                                   the answer to an order
//   in:  647 toggle | 647 next | 647 previous
// macOS hands every command to the active player, whatever player it names. So an order makes its player
// the active one, waits until that is true, sends the command and gives the place back.

@interface NSObject (MediaRemote)
- (id)initWithOrigin:(id)origin client:(id)client player:(id)player;
- (id)initWithPlayerPath:(id)path;
- (void)requestNowPlayingInfoOnQueue:(id)q completion:(void (^)(NSDictionary *, NSError *))done;
- (void)requestIsPlayingOnQueue:(id)q completion:(void (^)(BOOL, NSError *))done;
- (void)requestNowPlayingItemArtworkOnQueue:(id)q completion:(void (^)(id, NSError *))done;
- (void)requestSupportedCommandsOnQueue:(id)q completion:(void (^)(NSArray *, NSError *))done;
+ (id)localNowPlayingPlayerPath;
@end

static dispatch_queue_t work, answers;
static void (*getClients)(dispatch_queue_t, void (^)(NSArray *));
static void *(*getOrigin)(void);
static NSMutableDictionary<NSNumber *, id> *requests, *owners, *paths;
static void (*choose)(CFStringRef);                              // the active player, NULL lets macOS decide again
static BOOL (*sendTo)(unsigned, CFDictionaryRef, id, unsigned, dispatch_queue_t, void (^)(unsigned, CFArrayRef));
static NSMutableDictionary<NSNumber *, NSString *> *covers;       // the cover already sent
static NSMutableDictionary<NSString *, NSNumber *> *tries;
static NSString *last;
static BOOL planned;

static void hold(void (^ask)(dispatch_block_t done)) {
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    ask(^{ dispatch_semaphore_signal(s); });
    dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
}

static NSString *print(id o) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:o options:NSJSONWritingSortedKeys error:nil];
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
}
static void say(NSString *line) { fputs(line.UTF8String, stdout); fputc('\n', stdout); fflush(stdout); }

/// Covers can be huge; the notch shows 104 points.
static NSData *small(NSData *d) {
    if (![d isKindOfClass:NSData.class] || !d.length || d.length > 20000000) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL);
    if (!src) return nil;
    NSDictionary *o = @{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @320, (id)kCGImageSourceCreateThumbnailWithTransform: @YES };
    CGImageRef i = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)o);
    CFRelease(src);
    if (!i) return nil;
    NSMutableData *out = [NSMutableData data];
    CGImageDestinationRef to = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out, CFSTR("public.jpeg"), 1, NULL);
    BOOL ok = NO;
    if (to) {
        CGImageDestinationAddImage(to, i, (__bridge CFDictionaryRef)@{ (id)kCGImageDestinationLossyCompressionQuality: @0.88 });
        ok = CGImageDestinationFinalize(to);
        CFRelease(to);
    }
    CGImageRelease(i);
    return ok ? out : nil;
}

static void look(void);
static void soon(double seconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), work, ^{ look(); });
}
/// Changes come in bunches; one look answers them all.
static void changed(void) {
    dispatch_async(work, ^{
        if (planned) return;
        planned = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), work, ^{ planned = NO; look(); });
    });
}

static int activeID(void) {
    id c = nil;
    @try { c = [[NSClassFromString(@"MRNowPlayingRequest") localNowPlayingPlayerPath] valueForKey:@"client"]; } @catch (id e) {}
    return [[c valueForKey:@"processIdentifier"] intValue];
}

/// YES when the command went to that player. Never sends anything to another one.
static BOOL order(NSNumber *pid, NSString *what) {
    id client = owners[pid], path = paths[pid], r = requests[pid];
    if (!client || !path || !r || !choose || !sendTo) return NO;
    unsigned command = [what isEqual:@"next"] ? 4 : [what isEqual:@"previous"] ? 5 : 0;
    if (!command) {
        __block BOOL playing = NO;
        hold(^(dispatch_block_t done) { [r requestIsPlayingOnQueue:answers completion:^(BOOL p, NSError *e) { playing = p; done(); }]; });
        command = playing ? 1 : 0;
    }
    BOOL ready = activeID() == pid.intValue;
    for (NSString *k in @[@"bundleIdentifier", @"parentApplicationBundleIdentifier"]) {
        NSString *name = ready ? nil : [client valueForKey:k];
        if (!name.length) continue;
        choose((__bridge CFStringRef)name);
        for (int i = 0; i < 40 && !ready; i++) { usleep(10000); ready = activeID() == pid.intValue; }
    }
    if (ready) hold(^(dispatch_block_t done) { sendTo(command, NULL, path, 0, answers, ^(unsigned e, CFArrayRef a) { done(); }); });
    choose(NULL);
    return ready;
}

static void look(void) {
    @autoreleasepool {
        __block NSArray *clients;
        hold(^(dispatch_block_t done) { getClients(answers, ^(NSArray *c) { clients = c; done(); }); });
        int active = activeID();

        NSMutableArray *all = [NSMutableArray array], *art = [NSMutableArray array];
        NSMutableSet *alive = [NSMutableSet set];
        for (id c in clients) {
            NSNumber *pid = @([[c valueForKey:@"processIdentifier"] intValue]);
            if ([alive containsObject:pid]) continue;
            id r = requests[pid];
            if (!r) {
                id path = [[NSClassFromString(@"MRPlayerPath") alloc] initWithOrigin:(__bridge id)getOrigin() client:c player:nil];
                r = path ? [[NSClassFromString(@"MRNowPlayingRequest") alloc] initWithPlayerPath:path] : nil;
                if (!r) continue;
                requests[pid] = r; owners[pid] = c; paths[pid] = path;
            }
            [alive addObject:pid];
            __block NSDictionary *info;
            hold(^(dispatch_block_t done) { [r requestNowPlayingInfoOnQueue:answers completion:^(NSDictionary *d, NSError *e) { info = d; done(); }]; });
            id (^get)(NSString *, Class) = ^id(NSString *k, Class kind) {
                id v = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:k]];
                return [v isKindOfClass:kind] ? v : nil;
            };
            NSString *title = get(@"Title", NSString.class);
            if (!title.length) continue;
            __block BOOL playing = NO;
            __block NSArray *commands;
            hold(^(dispatch_block_t done) { [r requestIsPlayingOnQueue:answers completion:^(BOOL p, NSError *e) { playing = p; done(); }]; });
            hold(^(dispatch_block_t done) { [r requestSupportedCommandsOnQueue:answers completion:^(NSArray *a, NSError *e) { commands = a; done(); }]; });
            NSMutableSet *can = [NSMutableSet set];
            for (id k in commands) if ([[k valueForKey:@"enabled"] boolValue]) [can addObject:@([[k valueForKey:@"command"] intValue])];

            NSMutableDictionary *o = [@{ @"id": pid, @"title": title, @"playing": @(playing), @"main": @((BOOL)(pid.intValue == active)),
                                         @"next": @([can containsObject:@4]), @"previous": @([can containsObject:@5]) } mutableCopy];
            o[@"app"] = [c valueForKey:@"parentApplicationBundleIdentifier"] ?: [c valueForKey:@"bundleIdentifier"];
            o[@"artist"] = get(@"Artist", NSString.class);
            for (NSString *k in @[@"Duration", @"ElapsedTime"]) {
                NSNumber *n = get(k, NSNumber.class);
                if (n && isfinite(n.doubleValue)) o[[k isEqual:@"Duration"] ? @"duration" : @"elapsed"] = n;
            }
            NSDate *stamp = get(@"Timestamp", NSDate.class);
            if (stamp) o[@"stamp"] = @(stamp.timeIntervalSince1970);
            [all addObject:o];

            NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%@", pid, title, o[@"artist"], get(@"ArtworkIdentifier", NSString.class)];
            if (![covers[pid] isEqual:key]) [art addObject:@[pid, title, key, r]];
        }
        for (NSNumber *pid in requests.allKeys) if (![alive containsObject:pid]) { [requests removeObjectForKey:pid]; [owners removeObjectForKey:pid]; [paths removeObjectForKey:pid]; [covers removeObjectForKey:pid]; }

        NSString *line = print(all);
        if (line && ![line isEqual:last]) { last = line; say(line); }

        // Programs often announce a track before its cover, so this looks a few times.
        for (NSArray *a in art) {
            int n = tries[a[2]].intValue;
            if (n >= 5) continue;
            if (tries.count > 200) [tries removeAllObjects];
            tries[a[2]] = @(n + 1);
            __block NSData *data;
            hold(^(dispatch_block_t done) { [a[3] requestNowPlayingItemArtworkOnQueue:answers completion:^(id w, NSError *e) { data = [w valueForKey:@"imageData"]; done(); }]; });
            NSData *picture = small(data);
            if (picture) {
                covers[a[0]] = a[2];
                [tries removeObjectForKey:a[2]];
                say(print(@{ @"id": a[0], @"title": a[1], @"art": [picture base64EncodedStringWithOptions:0] }));
            } else { soon(0.4 * (n + 1)); }
        }
    }
}

static void *listen(void *x) {
    char line[64];
    while (fgets(line, sizeof line, stdin)) {
        int pid = 0; char what[16] = "";
        if (sscanf(line, "%d %15s", &pid, what) != 2) continue;
        NSString *w = @(what);
        dispatch_async(work, ^{ @autoreleasepool {
            BOOL sent = order(@(pid), w);
            say(print(@{ @"id": @(pid), @"sent": @(sent) }));
            changed();
        } });
    }
    // Let an order finish, so that the active player is given back.
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    dispatch_async(work, ^{ dispatch_semaphore_signal(s); });
    dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    if (choose) choose(NULL);
    exit(0);
}

__attribute__((visibility("default"))) void snegir_players(void *a, void *b) {
    void *lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!lib) exit(1);
    getClients = dlsym(lib, "MRMediaRemoteGetNowPlayingClients");
    getOrigin = dlsym(lib, "MRMediaRemoteGetLocalOrigin");
    Class request = NSClassFromString(@"MRNowPlayingRequest");
    if (!getClients || !getOrigin || !NSClassFromString(@"MRPlayerPath") || ![request instancesRespondToSelector:@selector(requestNowPlayingInfoOnQueue:completion:)]
        || ![request instancesRespondToSelector:@selector(requestIsPlayingOnQueue:completion:)] || ![request instancesRespondToSelector:@selector(requestSupportedCommandsOnQueue:completion:)]
        || ![request instancesRespondToSelector:@selector(requestNowPlayingItemArtworkOnQueue:completion:)]) exit(1);
    work = dispatch_queue_create("players", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_UTILITY, 0));
    answers = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    choose = dlsym(lib, "MRMediaRemoteSetOverriddenNowPlayingApplication");
    sendTo = dlsym(lib, "MRMediaRemoteSendCommandToPlayer");
    if (choose) choose(NULL); // in case an earlier helper was killed in the middle of an order
    say(print(@{ @"able": @((BOOL)(choose && sendTo)) }));
    requests = [NSMutableDictionary dictionary]; owners = [NSMutableDictionary dictionary]; paths = [NSMutableDictionary dictionary]; covers = [NSMutableDictionary dictionary]; tries = [NSMutableDictionary dictionary];

    void (*signUp)(dispatch_queue_t) = dlsym(lib, "MRMediaRemoteRegisterForNowPlayingNotifications");
    if (signUp) signUp(answers);
    [NSNotificationCenter.defaultCenter addObserverForName:nil object:nil queue:nil usingBlock:^(NSNotification *n) {
        if ([n.name containsString:@"MediaRemote"] || [n.name containsString:@"NowPlaying"]) changed();
    }];
    // In case a change was not announced
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, work);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{ look(); });
    dispatch_resume(timer);

    pthread_t t;
    pthread_create(&t, NULL, listen, NULL);
    CFRunLoopRun();
}
