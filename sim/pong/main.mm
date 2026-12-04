#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/CAMetalLayer.h>

#include "Vpong.h"
#include "verilated.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>

namespace
{

constexpr int rasterWidth = 320;
constexpr int rasterHeight = 180;
constexpr int clocksPerFrame = 400 * 200;
constexpr int framesPerSecond = 60;
constexpr MTLPixelFormat displayFormat = MTLPixelFormatBGRA8Unorm;

using Clock = std::chrono::steady_clock;
constexpr auto frameInterval = std::chrono::duration_cast<Clock::duration>(
    std::chrono::duration<double>(1.0 / framesPerSecond));

struct Pixel
{
    std::uint8_t red;
    std::uint8_t green;
    std::uint8_t blue;
    std::uint8_t alpha;
};
static_assert(sizeof(Pixel) == 4);

using Frame = std::array<Pixel, rasterWidth * rasterHeight>;

struct Controls
{
    bool leftUp = false;
    bool leftDown = false;
    bool rightUp = false;
    bool rightDown = false;
    bool start = false;
    bool reset = false;
};

class PongMachine
{
  public:
    PongMachine()
    {
        model_.clk = 0;
        reset();
    }

    ~PongMachine()
    {
        model_.final();
    }

    void advanceFrame(const Controls &controls)
    {
        if (controls.reset)
        {
            reset();
        }
        model_.left_up = controls.leftUp;
        model_.left_down = controls.leftDown;
        model_.right_up = controls.rightUp;
        model_.right_down = controls.rightDown;
        model_.start = controls.start;

        // Scan the whole RTL raster, including blanking, so the game sees its
        // own frame tick.
        for (int cycle = 0; cycle < clocksPerFrame; ++cycle)
        {
            if (model_.video_active)
            {
                frame_[model_.pixel_y * rasterWidth + model_.pixel_x] = {
                    model_.red,
                    model_.green,
                    model_.blue,
                    255,
                };
            }
            clock();
            model_.start = 0;
        }
    }

    const Frame &frame() const
    {
        return frame_;
    }
    unsigned gameState() const
    {
        return model_.game_state;
    }
    unsigned leftPaddleY() const
    {
        return model_.left_paddle_y;
    }
    unsigned rightPaddleY() const
    {
        return model_.right_paddle_y;
    }

  private:
    void clock()
    {
        model_.clk = 1;
        model_.eval();
        model_.clk = 0;
        model_.eval();
    }

    void reset()
    {
        model_.reset = 1;
        model_.start = 0;
        model_.left_up = 0;
        model_.left_down = 0;
        model_.right_up = 0;
        model_.right_down = 0;
        model_.eval();
        clock();
        model_.reset = 0;
    }

    VerilatedContext context_;
    Vpong model_{&context_};
    Frame frame_{};
};

class MetalRenderer
{
  public:
    NSString *initialize(id<MTLDevice> device)
    {
        NSError *error = nil;
        auto bundle = NSBundle.mainBundle;
        auto url = [bundle URLForResource:@"CRT" withExtension:@"metal"];
        if (!url)
            return @"Missing CRT shader.";
        NSString *shader =
            [NSString stringWithContentsOfURL:url
                                     encoding:NSUTF8StringEncoding
                                        error:&error];
        if (!shader)
            return error.localizedDescription;
        id<MTLLibrary> library = [device newLibraryWithSource:shader
                                                      options:nil
                                                        error:&error];
        if (!library)
        {
            return error.localizedDescription
                       ?: @"Could not compile the Metal shader.";
        }

        MTLRenderPipelineDescriptor *descriptor =
            [MTLRenderPipelineDescriptor new];
        descriptor.vertexFunction =
            [library newFunctionWithName:@"sceneVertex"];
        descriptor.fragmentFunction =
            [library newFunctionWithName:@"sceneFragment"];
        descriptor.colorAttachments[0].pixelFormat = displayFormat;
        samples_ = [device supportsTextureSampleCount:4]
                       ? 4
                       : ([device supportsTextureSampleCount:2] ? 2 : 1);
        descriptor.rasterSampleCount = samples_;
        descriptor.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        pipeline_ = [device newRenderPipelineStateWithDescriptor:descriptor
                                                           error:&error];
        if (!pipeline_)
        {
            return error.localizedDescription
                       ?: @"Could not create the Metal render pipeline.";
        }

        auto depth = [MTLDepthStencilDescriptor new];
        depth.depthCompareFunction = MTLCompareFunctionLess;
        depth.depthWriteEnabled = YES;
        depthState_ = [device newDepthStencilStateWithDescriptor:depth];
        auto meshURL = [bundle URLForResource:@"studio" withExtension:@"mesh"];
        if (!meshURL)
            return @"Missing CRT mesh.";
        MTKTextureLoader *loader =
            [[MTKTextureLoader alloc] initWithDevice:device];
        NSArray<NSString *> *names =
            @[ @"veneer", @"ivory", @"charcoal", @"plaster", @"walnut" ];
        for (NSUInteger i = 0; i < names.count; ++i)
        {
            NSURL *mapURL = [bundle URLForResource:names[i]
                                     withExtension:@"png"];
            if (!mapURL)
                return
                    [@"Missing surface map: " stringByAppendingString:names[i]];
            maps_[i] = [loader
                newTextureWithContentsOfURL:mapURL
                                    options:@{
                                        MTKTextureLoaderOptionSRGB : @NO,
                                        MTKTextureLoaderOptionGenerateMipmaps :
                                            @YES
                                    }
                                      error:&error];
            if (!maps_[i])
                return error.localizedDescription;
        }
        NSData *data = [NSData dataWithContentsOfURL:meshURL];
        if (data.length < 88)
            return @"Invalid scene header.";
        const auto *bytes = static_cast<const uint8_t *>(data.bytes);
        memcpy(camera_.data(), bytes, 80);
        uint32_t counts[2];
        memcpy(counts, bytes + 80, 8);
        NSUInteger vertexBytes = NSUInteger(counts[0]) * 36;
        NSUInteger indexBytes = NSUInteger(counts[1]) * 4;
        if (!vertexBytes || !indexBytes ||
            data.length != 88 + vertexBytes + indexBytes)
            return @"Invalid scene mesh.";
        vertices_ = [device newBufferWithBytes:bytes + 88
                                        length:vertexBytes
                                       options:MTLResourceStorageModeShared];
        indices_ = [device newBufferWithBytes:bytes + 88 + vertexBytes
                                       length:indexBytes
                                      options:MTLResourceStorageModeShared];
        if (!vertices_ || !indices_ || !depthState_)
            return @"Could not allocate scene resources.";
        indexCount_ = counts[1];

        auto textureDescriptor = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                         width:rasterWidth
                                        height:rasterHeight
                                     mipmapped:YES];
        textureDescriptor.storageMode = device.hasUnifiedMemory
                                            ? MTLStorageModeShared
                                            : MTLStorageModeManaged;
        textureDescriptor.usage = MTLTextureUsageShaderRead;
        source_ = [device newTextureWithDescriptor:textureDescriptor];
        queue_ = [device newCommandQueue];
        return source_ && queue_ ? nil
                                 : @"Could not allocate Metal resources for "
                                   @"the video output.";
    }

    id<MTLCommandBuffer> encode(const Frame &frame,
                                MTLRenderPassDescriptor *pass)
    {
        // Avoid writing into the texture while the previous presentation still
        // samples it.
        if (inFlight_ && inFlight_.status < MTLCommandBufferStatusCompleted)
        {
            return nil;
        }
        [source_ replaceRegion:MTLRegionMake2D(0, 0, rasterWidth, rasterHeight)
                   mipmapLevel:0
                     withBytes:frame.data()
                   bytesPerRow:rasterWidth * sizeof(Pixel)];

        // Leave the caller's single-sample target intact for presentation or
        // readback.
        pass = [pass copy];
        auto *attachment = pass.colorAttachments[0];
        id<MTLTexture> target = attachment.texture;
        attachment.loadAction = MTLLoadActionClear;
        attachment.storeAction = MTLStoreActionStore;
        attachment.clearColor = MTLClearColorMake(0, 0, 0, 1);

        const double width = attachment.texture.width;
        const double height = attachment.texture.height;
        double scale = std::min(width / 1536., height / 1024.);
        const double scaledWidth = std::floor(1536. * scale);
        const double scaledHeight = std::floor(1024. * scale);
        const MTLViewport viewport = {
            std::floor((width - scaledWidth) / 2),
            std::floor((height - scaledHeight) / 2),
            scaledWidth,
            scaledHeight,
            0,
            1,
        };

        if (!depth_ || depth_.width != attachment.texture.width ||
            depth_.height != attachment.texture.height)
        {
            auto d = [MTLTextureDescriptor
                texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float
                                             width:attachment.texture.width
                                            height:attachment.texture.height
                                         mipmapped:NO];
            d.sampleCount = samples_;
            if (samples_ > 1)
                d.textureType = MTLTextureType2DMultisample;
            d.usage = MTLTextureUsageRenderTarget;
            d.storageMode = MTLStorageModePrivate;
            depth_ = [source_.device newTextureWithDescriptor:d];
            if (samples_ > 1)
            {
                d.pixelFormat = displayFormat;
                multisampleColor_ = [source_.device newTextureWithDescriptor:d];
            }
        }
        if (samples_ > 1)
        {
            attachment.texture = multisampleColor_;
            attachment.resolveTexture = target;
            attachment.storeAction = MTLStoreActionMultisampleResolve;
        }
        pass.depthAttachment.texture = depth_;
        pass.depthAttachment.loadAction = MTLLoadActionClear;
        pass.depthAttachment.storeAction = MTLStoreActionDontCare;
        pass.depthAttachment.clearDepth = 1;
        id<MTLCommandBuffer> command = [queue_ commandBuffer];
        id<MTLBlitCommandEncoder> mipmaps = [command blitCommandEncoder];
        [mipmaps generateMipmapsForTexture:source_];
        [mipmaps endEncoding];
        id<MTLRenderCommandEncoder> encoder =
            [command renderCommandEncoderWithDescriptor:pass];
        [encoder setRenderPipelineState:pipeline_];
        [encoder setViewport:viewport];
        [encoder setDepthStencilState:depthState_];
        [encoder setFragmentTextures:maps_ withRange:NSMakeRange(1, 5)];
        [encoder setVertexBytes:camera_.data() length:80 atIndex:1];
        [encoder setFragmentBytes:camera_.data() length:80 atIndex:1];
        [encoder setVertexBuffer:vertices_ offset:0 atIndex:0];
        [encoder setFragmentTexture:source_ atIndex:0];
        [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle
                            indexCount:indexCount_
                             indexType:MTLIndexTypeUInt32
                           indexBuffer:indices_
                     indexBufferOffset:0];
        [encoder endEncoding];
        inFlight_ = command;
        return command;
    }

  private:
    id<MTLRenderPipelineState> pipeline_;
    id<MTLDepthStencilState> depthState_;
    std::array<float, 20> camera_;
    id<MTLBuffer> vertices_, indices_;
    NSUInteger indexCount_;
    id<MTLTexture> maps_[5];
    NSUInteger samples_;
    id<MTLTexture> source_, depth_, multisampleColor_;
    id<MTLCommandQueue> queue_;
    id<MTLCommandBuffer> inFlight_;
};

int smokeTest(id<MTLDevice> device)
{
    if (!device)
    {
        std::fprintf(stderr,
                     "Metal smoke test requires an available Metal device.\n");
        return 77;
    }

    MetalRenderer renderer;
    if (NSString *error = renderer.initialize(device))
    {
        std::fprintf(stderr, "Metal setup failed: %s\n", error.UTF8String);
        return 1;
    }

    PongMachine machine;
    machine.advanceFrame({});
    const Frame ready = machine.frame();
    const unsigned initialLeft = machine.leftPaddleY();
    const unsigned initialRight = machine.rightPaddleY();
    Controls controls;
    controls.start = true;
    controls.leftUp = true;
    controls.rightDown = true;
    machine.advanceFrame(controls);
    controls.start = false;
    machine.advanceFrame(controls);
    const Frame &playing = machine.frame();
    if (machine.gameState() != 1 || machine.leftPaddleY() >= initialLeft ||
        machine.rightPaddleY() <= initialRight ||
        std::memcmp(ready.data(), playing.data(), sizeof(Frame)) == 0)
    {
        std::fprintf(
            stderr,
            "Keyboard controls did not change the RTL game and scanout.\n");
        return 1;
    }

    constexpr NSUInteger width = 1152, height = 768;
    constexpr NSUInteger bytesPerRow =
        (width * sizeof(Pixel) + 255) / 256 * 256;
    auto targetDescriptor =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:displayFormat
                                                           width:width
                                                          height:height
                                                       mipmapped:NO];
    targetDescriptor.storageMode = MTLStorageModePrivate;
    targetDescriptor.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> target = [device newTextureWithDescriptor:targetDescriptor];
    id<MTLBuffer> readback =
        [device newBufferWithLength:bytesPerRow * height
                            options:MTLResourceStorageModeShared];
    if (!target || !readback)
    {
        std::fprintf(stderr,
                     "Could not allocate Metal smoke test resources.\n");
        return 1;
    }

    MTLRenderPassDescriptor *pass =
        [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    auto render = [&](const Frame &input)
    {
        id<MTLCommandBuffer> command = renderer.encode(input, pass);
        id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
        [blit copyFromTexture:target
                         sourceSlice:0
                         sourceLevel:0
                        sourceOrigin:MTLOriginMake(0, 0, 0)
                          sourceSize:MTLSizeMake(width, height, 1)
                            toBuffer:readback
                   destinationOffset:0
              destinationBytesPerRow:bytesPerRow
            destinationBytesPerImage:bytesPerRow * height];
        [blit endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted)
        {
            NSString *error = command.error.localizedDescription
                                  ?: @"Could not complete the Metal command.";
            std::fprintf(stderr, "Metal rendering failed: %s\n",
                         error.UTF8String);
            return false;
        }

        return true;
    };
    Frame dark{};
    if (!render(dark))
        return 1;
    NSData *baseline = [NSData dataWithBytes:readback.contents
                                      length:readback.length];
    if (!render(playing))
        return 1;
    const auto *data = static_cast<const std::uint8_t *>(readback.contents);
    const auto *base = static_cast<const uint8_t *>(baseline.bytes);
    NSUInteger lit = 0, paddleSamples = 0;
    for (NSUInteger y = 0; y < height; ++y)
    {
        for (NSUInteger x = 0; x < width; ++x)
        {
            NSUInteger offset = y * bytesPerRow + x * 4;
            int green = data[offset + 1] - base[offset + 1];
            if (green > 2)
            {
                if (x < width * .22 || x > width * .65 || y < height * .16 ||
                    y > height * .72 ||
                    green < data[offset + 2] - base[offset + 2])
                {
                    std::fprintf(
                        stderr,
                        "Phosphor escaped the glass or lost its green tint.\n");
                    return 1;
                }
                ++lit;
                if (green > 80)
                    ++paddleSamples;
            }
        }
    }
    if (lit < 10000 || paddleSamples < 70)
    {
        std::fprintf(stderr, "CRT scanout missing visible game detail.\n");
        return 1;
    }
    std::printf("Live green phosphor verified on %s.\n",
                device.name.UTF8String);
    return 0;
}

} // namespace

@interface PongView : MTKView <MTKViewDelegate>
- (instancetype)initWithDevice:(id<MTLDevice>)device error:(NSString **)error;
- (void)releaseControls;
@end

@implementation PongView
{
    std::unique_ptr<PongMachine> _machine;
    MetalRenderer _renderer;
    Controls _controls;
    Clock::time_point _nextFrame;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device error:(NSString **)error
{
    self = [super initWithFrame:NSZeroRect device:device];
    if (self)
    {
        *error = _renderer.initialize(device);
        if (*error)
        {
            return nil;
        }
        _machine = std::make_unique<PongMachine>();
        self.colorPixelFormat = displayFormat;
        self.preferredFramesPerSecond = framesPerSecond;
        self.delegate = self;
    }
    return self;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (void)releaseControls
{
    _controls = {};
}

- (BOOL)handleKey:(NSEvent *)event pressed:(BOOL)pressed
{
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if (key.length != 1)
    {
        return NO;
    }
    switch ([key characterAtIndex:0])
    {
    case 'w':
        _controls.leftUp = pressed;
        break;
    case 's':
        _controls.leftDown = pressed;
        break;
    case NSUpArrowFunctionKey:
        _controls.rightUp = pressed;
        break;
    case NSDownArrowFunctionKey:
        _controls.rightDown = pressed;
        break;
    case ' ':
        _controls.start |= pressed && !event.isARepeat;
        break;
    case 'r':
        _controls.reset |= pressed && !event.isARepeat;
        break;
    default:
        return NO;
    }
    return YES;
}

- (void)keyDown:(NSEvent *)event
{
    if (![self handleKey:event pressed:YES])
    {
        [super keyDown:event];
    }
}

- (void)keyUp:(NSEvent *)event
{
    if (![self handleKey:event pressed:NO])
    {
        [super keyUp:event];
    }
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size
{
}

- (void)drawInMTKView:(MTKView *)view
{
    const auto now = Clock::now();
    // Keep the game at 60 Hz on displays with other refresh rates. Discard a
    // long backlog when the view resumes after an interruption.
    if (now - _nextFrame > 4 * frameInterval)
    {
        _nextFrame = now;
    }
    for (; _nextFrame <= now; _nextFrame += frameInterval)
    {
        _machine->advanceFrame(_controls);
        _controls.start = false;
        _controls.reset = false;
    }

    MTLRenderPassDescriptor *pass = view.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable = view.currentDrawable;
    if (pass && drawable)
    {
        id<MTLCommandBuffer> command =
            _renderer.encode(_machine->frame(), pass);
        [command presentDrawable:drawable];
        [command commit];
    }
}

@end

@interface PongApplication : NSObject <NSApplicationDelegate, NSWindowDelegate>
@end

@implementation PongApplication
{
    NSWindow *_window;
    PongView *_view;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    NSString *error = @"No Metal device is available.";
    if (device)
    {
        _view = [[PongView alloc] initWithDevice:device error:&error];
    }
    if (!_view)
    {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Pong could not open its Metal window";
        alert.informativeText = error;
        [alert runModal];
        [NSApp terminate:nil];
        return;
    }

    NSMenu *menu = [NSMenu new];
    NSMenuItem *appItem = [menu addItemWithTitle:@"Pong"
                                          action:nil
                                   keyEquivalent:@""];
    appItem.submenu = [[NSMenu alloc] initWithTitle:@"Pong"];
    [appItem.submenu addItemWithTitle:@"Quit Pong"
                               action:@selector(terminate:)
                        keyEquivalent:@"q"];
    NSApp.mainMenu = menu;

    constexpr CGFloat controlsHeight = 36;
    _window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 1080, 720 + controlsHeight)
                  styleMask:NSWindowStyleMaskTitled |
                            NSWindowStyleMaskClosable |
                            NSWindowStyleMaskMiniaturizable |
                            NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    _window.title = @"Pong";
    _window.releasedWhenClosed = NO;
    _window.contentMinSize =
        NSMakeSize(rasterWidth, rasterHeight + controlsHeight);
    _window.delegate = self;

    NSView *content = _window.contentView;
    NSTextField *controls = [NSTextField
        labelWithString:@"W / S  Left     ↑ / ↓  Right     Space  Serve / "
                        @"Restart     R  Reset     First to 5"];
    controls.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    controls.textColor = NSColor.secondaryLabelColor;
    controls.alignment = NSTextAlignmentCenter;
    controls.lineBreakMode = NSLineBreakByWordWrapping;
    controls.maximumNumberOfLines = 2;
    controls.translatesAutoresizingMaskIntoConstraints = NO;
    _view.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_view];
    [content addSubview:controls];
    [NSLayoutConstraint activateConstraints:@[
        [_view.topAnchor constraintEqualToAnchor:content.topAnchor],
        [_view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [_view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [_view.bottomAnchor constraintEqualToAnchor:content.bottomAnchor
                                           constant:-controlsHeight],
        [controls.centerYAnchor constraintEqualToAnchor:_view.bottomAnchor
                                               constant:controlsHeight / 2],
        [controls.leadingAnchor constraintEqualToAnchor:content.leadingAnchor
                                               constant:8],
        [controls.trailingAnchor constraintEqualToAnchor:content.trailingAnchor
                                                constant:-8],
    ]];

    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [_window makeFirstResponder:_view];
    if (@available(macOS 14.0, *))
    {
        [NSApp activate];
    }
    else
    {
        [NSApp activateIgnoringOtherApps:YES];
    }
}

- (void)windowDidResignKey:(NSNotification *)notification
{
    [_view releaseControls];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:
    (NSApplication *)application
{
    return YES;
}

@end

int main(int argc, char *argv[])
{
    @autoreleasepool
    {
        if (argc == 2 && std::strcmp(argv[1], "--smoke-test") == 0)
        {
            return smokeTest(MTLCreateSystemDefaultDevice());
        }

        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) PongApplication *delegate =
            [PongApplication new];
        NSApp.delegate = delegate;
        [NSApp run];
    }
    return 0;
}
