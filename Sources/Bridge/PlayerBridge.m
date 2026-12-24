// Reports what chosen apps are playing, as JSON lines on stdout: {"players": [{...}, ...]}.
//
// Only Apple's own programs may read Now Playing, so Lyps loads this library into /usr/bin/perl,
// a technique from ungive/mediaremote-adapter. macOS calls one app "now playing", whichever
// started last, so a browser tab can hide a song that's still going. This reads each player on its
// own instead, and macOS notifies about every one of them.

#import <Foundation/Foundation.h>
#import <dlfcn.h>

@interface NSObject (MediaRemoteClient)
- (NSString *)bundleIdentifier;
@end

static dispatch_queue_t queue;
static NSSet<NSString *> *wanted;
static void (*getClients)(dispatch_queue_t, void (^)(NSArray *));
static void (*getInfo)(id client, id origin, BOOL artwork, dispatch_queue_t, void (^)(NSDictionary *));
static void (*getState)(id client, id origin, dispatch_queue_t, void (^)(unsigned));
static id (*localOrigin)(void);

// macOS sometimes unloads a song's artwork for a moment, so the last one seen is kept per song.
static NSMutableDictionary<NSString *, NSArray *> *lastArtwork;

static NSDictionary *describe(NSString *app, NSDictionary *info, BOOL playing) {
    id (^value)(NSString *, Class) = ^id(NSString *key, Class type) {
        id found = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
        return [found isKindOfClass:type] ? found : nil;
    };
    // Live streams report an infinite length, which JSON can't hold.
    NSNumber * (^number)(NSString *, double) = ^NSNumber *(NSString *key, double scale) {
        double found = [value(key, NSNumber.class) doubleValue];
        return @(isfinite(found) ? found * scale : 0);
    };
    NSDate *stamp = value(@"Timestamp", NSDate.class) ?: [NSDate date];
    NSString *title = value(@"Title", NSString.class) ?: @"", *artist = value(@"Artist", NSString.class) ?: @"";
    NSMutableDictionary *player = [@{
        @"bundleIdentifier" : app,
        @"title" : title,
        @"artist" : artist,
        @"album" : value(@"Album", NSString.class) ?: @"",
        @"trackNumber" : number(@"TrackNumber", 1),
        @"durationMicros" : number(@"Duration", 1e6),
        @"elapsedTimeMicros" : number(@"ElapsedTime", 1e6),
        @"timestampEpochMicros" : @(stamp.timeIntervalSince1970 * 1e6),
        @"playbackRate" : number(@"PlaybackRate", 1),
        @"playing" : @(playing),
    } mutableCopy];

    NSString *song = [NSString stringWithFormat:@"%@\n%@", title, artist];
    NSString *artwork = [value(@"ArtworkData", NSData.class) base64EncodedStringWithOptions:0];
    if (artwork.length) lastArtwork[app] = @[ song, artwork ];
    else if ([lastArtwork[app].firstObject isEqual:song]) artwork = lastArtwork[app].lastObject;
    if (artwork.length) player[@"artworkData"] = artwork;
    return player;
}

static void print(NSArray *players) {
    static NSData *last;
    NSData *line = [NSJSONSerialization dataWithJSONObject:@{@"players" : players}
                                                   options:NSJSONWritingSortedKeys error:nil];
    if (!line || [line isEqual:last]) return;
    last = line;
    fwrite(line.bytes, 1, line.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static void readPlayers(void) {
    getClients(queue, ^(NSArray *clients) {
        NSMutableArray *players = [NSMutableArray array];
        dispatch_group_t group = dispatch_group_create();
        for (id client in clients) {
            NSString *app = [client bundleIdentifier];
            if (!app || ![wanted containsObject:app]) continue;
            dispatch_group_enter(group);
            getState(client, localOrigin(), queue, ^(unsigned state) {
                getInfo(client, localOrigin(), YES, queue, ^(NSDictionary *info) {
                    if (info.count) [players addObject:describe(app, info, state == 1)];
                    dispatch_group_leave(group);
                });
            });
        }
        dispatch_group_notify(group, queue, ^{ print(players); });
    });
}

// One change arrives as a burst of notifications; this reads once, after the burst.
static void readSoon(void) {
    static BOOL scheduled;
    if (scheduled) return;
    scheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), queue, ^{
        scheduled = NO;
        readPlayers();
    });
}

// LYPS_PLAYERS holds the bundle IDs to follow, separated by commas.
void lyps_stream(void) {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    getClients = dlsym(mr, "MRMediaRemoteGetNowPlayingClients");
    getInfo = dlsym(mr, "MRMediaRemoteGetNowPlayingInfoForClient");
    getState = dlsym(mr, "MRMediaRemoteGetPlaybackStateForClient");
    localOrigin = dlsym(mr, "MRMediaRemoteGetLocalOrigin");
    void (*notify)(dispatch_queue_t) = dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications");
    if (!getClients || !getInfo || !getState || !localOrigin || !notify) exit(1);

    queue = dispatch_queue_create("app.lyps.bridge", DISPATCH_QUEUE_SERIAL);
    lastArtwork = [NSMutableDictionary dictionary];
    wanted = [NSSet setWithArray:[@(getenv("LYPS_PLAYERS") ?: "") componentsSeparatedByString:@","]];

    // Ends with Lyps, however Lyps ends.
    dispatch_source_t parent = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, getppid(), DISPATCH_PROC_EXIT, queue);
    dispatch_source_set_event_handler(parent, ^{ exit(0); });
    dispatch_resume(parent);

    [NSNotificationCenter.defaultCenter addObserverForName:nil object:nil queue:nil usingBlock:^(NSNotification *note) {
        if ([note.name containsString:@"MediaRemote"]) dispatch_async(queue, ^{ readSoon(); });
    }];
    notify(queue);
    dispatch_async(queue, ^{ readPlayers(); });
    CFRunLoopRun();
}
