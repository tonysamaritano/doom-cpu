#include "display.h"
#import <AppKit/AppKit.h>
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>

@interface FramebufferView : NSView
@property(nonatomic, strong) NSImage *image;
@end

@implementation FramebufferView
- (void)drawRect:(NSRect)dirtyRect
{
    [NSColor.blackColor setFill];
    NSRectFill(dirtyRect);
    if (!self.image)
        return;

    const NSSize raster = self.image.size;
    const NSRect bounds = self.bounds;
    const CGFloat scale = std::min(NSWidth(bounds) / raster.width,
                                   NSHeight(bounds) / raster.height);
    const CGFloat width = raster.width * scale;
    const CGFloat height = raster.height * scale;
    const NSRect destination = NSMakeRect(
        NSMidX(bounds) - width / 2, NSMidY(bounds) - height / 2, width, height);
    NSGraphicsContext.currentContext.imageInterpolation =
        NSImageInterpolationNone;
    [self.image drawInRect:destination];
}
@end

using Clock = std::chrono::steady_clock;

struct FramebufferWindow::App
{
    NSWindow *window;
    FramebufferView *view;
    NSSize raster;
    Clock::time_point next_refresh = Clock::now();
};

FramebufferWindow::FramebufferWindow(ImageSize size, bool lcd)
    : size(size), app(std::make_unique<App>())
{
    @autoreleasepool
    {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp finishLaunching];

        app->raster = NSMakeSize(size.width, size.height);
        const CGFloat scale = 720.0 / std::max(size.width, size.height);
        const NSRect frame = NSMakeRect(0, 0, std::max(1.0, size.width * scale),
                                        std::max(1.0, size.height * scale));
        app->window =
            [[NSWindow alloc] initWithContentRect:frame
                                        styleMask:NSWindowStyleMaskTitled |
                                                  NSWindowStyleMaskClosable |
                                                  NSWindowStyleMaskResizable
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
        app->window.title =
            lcd ? @"RISC-DOOM SPI LCD" : @"RISC-DOOM Framebuffer";
        app->window.releasedWhenClosed = NO;
        app->view = [[FramebufferView alloc] initWithFrame:frame];
        if (!app->window || !app->view)
            return;
        app->window.contentView = app->view;
        [app->window center];
        [app->window makeKeyAndOrderFront:nil];
        if (@available(macOS 14.0, *))
            [NSApp activate];
        else
            [NSApp activateIgnoringOtherApps:YES];
    }
}

FramebufferWindow::~FramebufferWindow() = default;

bool FramebufferWindow::is_open() const
{
    return app->window.visible;
}

bool FramebufferWindow::wants_frame()
{
    const auto now = Clock::now();
    if (now < app->next_refresh || !app->window.visible)
        return false;
    app->next_refresh = now + std::chrono::milliseconds(33);
    return poll_events();
}

bool FramebufferWindow::poll_events()
{
    @autoreleasepool
    {
        while (NSEvent *event =
                   [NSApp nextEventMatchingMask:NSEventMaskAny
                                      untilDate:NSDate.distantPast
                                         inMode:NSDefaultRunLoopMode
                                        dequeue:YES])
        {
            [NSApp sendEvent:event];
        }
    }
    return app->window.visible;
}

bool FramebufferWindow::show(const std::vector<uint8_t> &pixels)
{
    if (!app->window.visible)
        return true;
    if (!size.matches(pixels))
    {
        std::fputs("Cannot display framebuffer with incorrect pixel count\n",
                   stderr);
        return false;
    }
    @autoreleasepool
    {
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:nullptr
                          pixelsWide:app->raster.width
                          pixelsHigh:app->raster.height
                       bitsPerSample:8
                     samplesPerPixel:3
                            hasAlpha:NO
                            isPlanar:NO
                      colorSpaceName:NSDeviceRGBColorSpace
                         bytesPerRow:app->raster.width * 3
                        bitsPerPixel:24];
        NSImage *image = [[NSImage alloc] initWithSize:app->raster];
        unsigned char *data = bitmap.bitmapData;
        if (!data || !image)
        {
            std::fputs("Cannot display framebuffer image\n", stderr);
            return false;
        }
        std::memcpy(data, pixels.data(), pixels.size());
        [image addRepresentation:bitmap];
        app->view.image = image;
        app->view.needsDisplay = YES;
        [app->view displayIfNeeded];
        [NSApp updateWindows];
    }
    return true;
}

void FramebufferWindow::wait_until_closed()
{
    while (app->window.visible)
    {
        @autoreleasepool
        {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                                                untilDate:NSDate.distantFuture
                                                   inMode:NSDefaultRunLoopMode
                                                  dequeue:YES];
            if (event)
                [NSApp sendEvent:event];
            [NSApp updateWindows];
        }
    }
}
