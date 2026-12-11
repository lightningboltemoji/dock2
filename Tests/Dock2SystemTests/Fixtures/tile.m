// The test app's Dock tile plug-in: prints where a picture would go, draws red, and after a moment the app's own icon.
#import <AppKit/AppKit.h>

@interface TilePlugIn : NSObject <NSDockTilePlugIn>
@end

@implementation TilePlugIn
- (void)setDockTile:(NSDockTile *)tile {
    if (!tile) return;
    puts("a plug-in may print");
    fflush(stdout);
    NSBox *red = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    red.boxType = NSBoxCustom;
    red.borderWidth = 0;
    red.fillColor = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    tile.contentView = red;
    [tile display];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        tile.contentView = nil;
        [tile display];
    });
}
@end
