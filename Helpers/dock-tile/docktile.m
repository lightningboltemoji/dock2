// Hosts one app's Dock tile plug-in (`NSDockTilePlugIn`) for dock2, as the system Dock hosts it, in a process of
// its own: it is the app's code, and dock2 runs none of that. Each picture the plug-in puts on its tile goes to
// stdout as a big-endian 32-bit length and a PNG; a length of 0 is the app's own icon back. Ends when stdin does.
//
// Usage: dock2-tile /path/to/App.app/Contents/PlugIns/Tile.docktileplugin
// Exits 1 when it cannot load it, which trying again would not change.

#import <AppKit/AppKit.h>
#import <dlfcn.h>

static const CGFloat kTileSize = 128;
// The largest tile, 256 pt, at 2x.
static const NSInteger kPixels = 512;
// A plug-in may display as often as it likes; dock2 draws its tile at most this often.
static const NSTimeInterval kInterval = 0.1;

static int gOutput;

static void fail(NSString *message) {
    fprintf(stderr, "dock2-tile: %s\n", message.UTF8String);
    exit(1);
}

static void report(NSData *picture) {
    uint32_t length = htonl((uint32_t)picture.length);
    NSMutableData *frame = [NSMutableData dataWithBytes:&length length:sizeof length];
    [frame appendData:picture];
    const char *bytes = frame.bytes;
    size_t left = frame.length;
    while (left > 0) {
        ssize_t written = write(gOutput, bytes, left);
        if (written < 0 && errno == EINTR) continue;
        // dock2 is gone.
        if (written <= 0) exit(0);
        bytes += written;
        left -= (size_t)written;
    }
}

/// Drawn into a bitmap, every image leaves CoreGraphics a scaled copy, kept until there are some hundreds of MB of
/// them. Private, so looked up by name: without it they are kept, and dock2 says so (`DockTilePlugIns.mostMemory`).
static void forgetScaledImages(void) {
    static void (*purge)(void);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ purge = dlsym(RTLD_DEFAULT, "CGRIPImageCachePurge"); });
    if (purge) purge();
}

/// The tile the plug-in is given. `NSDockTile`'s own drawing would go to the Dock.
@interface HostedTile : NSDockTile
@end

@implementation HostedTile {
    NSView *_view;
    NSString *_badge;
    NSWindow *_window;
    NSData *_sent;
    BOOL _waiting;
}

- (NSSize)size { return NSMakeSize(kTileSize, kTileSize); }
- (NSView *)contentView { return _view; }
- (void)setContentView:(NSView *)view { _view = view; }
// A badge is not drawn: dock2 reads every app's off the system Dock.
- (NSString *)badgeLabel { return _badge; }
- (void)setBadgeLabel:(NSString *)label { _badge = [label copy]; }
- (BOOL)showsApplicationBadge { return YES; }
- (void)setShowsApplicationBadge:(BOOL)shows {}
- (id)owner { return NSApp; }

- (void)display {
    if (!NSThread.isMainThread) return dispatch_async(dispatch_get_main_queue(), ^{ [self display]; });
    if (_waiting) return;
    _waiting = YES;
    // The first at once; from then on, what came in the interval is one picture.
    NSTimeInterval delay = _sent ? kInterval : 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self->_waiting = NO;
        NSData *picture = [self picture];
        if ([picture isEqual:self->_sent]) return;
        self->_sent = picture;
        report(picture);
    });
}

/// The view as a PNG, empty when the plug-in has none up.
- (NSData *)picture {
    if (!_view) return NSData.data;
    if (!_window) {
        _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kTileSize, kTileSize) styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered defer:YES];
        _window.releasedWhenClosed = NO;
    }
    if (_window.contentView != _view) _window.contentView = _view;
    _view.frame = NSMakeRect(0, 0, kTileSize, kTileSize);
    [_view layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:kPixels pixelsHigh:kPixels bitsPerSample:8
                                                              samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
                                                                  bytesPerRow:0 bitsPerPixel:0];
    rep = [rep bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.displayP3ColorSpace];
    rep.size = _view.bounds.size;
    [_view cacheDisplayInRect:_view.bounds toBitmapImageRep:rep];
    forgetScaledImages();
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] ?: NSData.data;
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) fail(@"takes a plug-in's path");
        // What the plug-in prints must not land among the pictures.
        gOutput = dup(STDOUT_FILENO);
        dup2(STDERR_FILENO, STDOUT_FILENO);
        signal(SIGPIPE, SIG_IGN);

        dispatch_source_t input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(input, ^{
            char byte;
            if (read(STDIN_FILENO, &byte, 1) == 0) exit(0);
        });
        dispatch_resume(input);

        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        NSString *path = @(argv[1]);
        NSBundle *bundle = [NSBundle bundleWithPath:path];
        NSError *error;
        if (![bundle loadAndReturnError:&error]) fail([NSString stringWithFormat:@"%@: %@", path, error.localizedDescription]);
        Class type = bundle.principalClass;
        if (![type instancesRespondToSelector:@selector(setDockTile:)]) fail([NSString stringWithFormat:@"%@: not a Dock tile plug-in", path]);
        id<NSDockTilePlugIn> plug = [[type alloc] init];
        HostedTile *tile = [HostedTile new];
        // Drained, or what it makes its first picture from is kept for good: 64 MB, Clock's.
        @autoreleasepool { [plug setDockTile:tile]; }
        [NSApp run];
        // Both live as long as the process does.
        (void)plug;
        (void)tile;
    }
    return 0;
}
