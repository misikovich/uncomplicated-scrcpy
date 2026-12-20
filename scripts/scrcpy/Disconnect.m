#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <QuartzCore/QuartzCore.h>
#include <SDL3/SDL.h>

// Read the composited frame once, before SDL presents and releases the buffer.
static CGImageRef copyFrame(SDL_Renderer *renderer) {
    SDL_Surface *frame = SDL_RenderReadPixels(renderer, NULL);
    if (!frame) return NULL;
    SDL_Surface *rgba = SDL_ConvertSurface(frame, SDL_PIXELFORMAT_RGBA32);
    SDL_DestroySurface(frame);
    if (!rgba) return NULL;

    NSData *pixels = [NSData dataWithBytes:rgba->pixels length:rgba->pitch * rgba->h];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(rgba->w, rgba->h, 8, 32, rgba->pitch, space,
                                     (CGBitmapInfo)kCGImageAlphaNoneSkipLast, provider, NULL, true,
                                     kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    SDL_DestroySurface(rgba);
    return image;
}

static void animate(CALayer *layer, NSString *key, NSNumber *from, NSNumber *to) {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:key];
    animation.fromValue = from;
    animation.toValue = to;
    animation.duration = 0.45;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [layer addAnimation:animation forKey:key];
}

void show_disconnect(SDL_Window *window, SDL_Renderer *renderer) {
    @autoreleasepool {
        NSWindow *native = (__bridge NSWindow *)SDL_GetPointerProperty(
            SDL_GetWindowProperties(window), SDL_PROP_WINDOW_COCOA_WINDOW_POINTER, NULL);
        NSView *content = native.contentView;
        if (!content) return;

        NSView *overlay = [[NSView alloc] initWithFrame:content.bounds];
        overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        overlay.wantsLayer = YES;
        overlay.layer.backgroundColor = NSColor.blackColor.CGColor;
        overlay.layer.masksToBounds = YES;
        [content addSubview:overlay];

        CGImageRef image = copyFrame(renderer);
        if (image) {
            CALayer *photo = [CALayer layer];
            photo.frame = overlay.bounds;
            photo.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
            photo.contents = (__bridge id)image;
            CGImageRelease(image);
            photo.contentsGravity = kCAGravityResizeAspectFill;
            CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"];
            blur.name = @"blur";
            [blur setValue:@36 forKey:kCIInputRadiusKey];
            photo.filters = @[blur];
            photo.opacity = 0.43;
            [overlay.layer addSublayer:photo];
            animate(photo, @"filters.blur.inputRadius", @0, @36);
            animate(photo, @"opacity", @1, @0.43);
        }

        NSTextField *label = [NSTextField wrappingLabelWithString:@"Stream disconnected"];
        label.font = [NSFont systemFontOfSize:21 weight:NSFontWeightSemibold];
        label.textColor = NSColor.whiteColor;
        label.alignment = NSTextAlignmentCenter;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.wantsLayer = YES;
        [overlay addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
            [label.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor],
            [label.widthAnchor constraintEqualToAnchor:overlay.widthAnchor multiplier:0.92],
        ]];
        [overlay layoutSubtreeIfNeeded];
        animate(label.layer, @"opacity", @0, @1);
    }
}
