// Linked into scrcpy. Each mirror has its own process and one Cocoa window.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#include <SDL3/SDL.h>
#include <libavutil/frame.h>
#include <os/lock.h>

// scrcpy's playback callback supplies interleaved stereo float PCM at 48 kHz.
// Never wait for the encoder or allocate memory on the audio device thread.
enum { sampleRate = 48000, bytesPerFrame = 2 * sizeof(float), capacity = sampleRate / 2 };
static os_unfair_lock audioLock = OS_UNFAIR_LOCK_INIT;
static float pending[capacity * 2];
static uint32_t pendingCount;
static bool listening;

void capture_audio(const void *samples, uint32_t frames) {
    if (!os_unfair_lock_trylock(&audioLock)) return;
    if (listening) {
        frames = MIN(frames, capacity - pendingCount);
        memcpy(pending + 2 * pendingCount, samples, frames * bytesPerFrame);
        pendingCount += frames;
    }
    os_unfair_lock_unlock(&audioLock);
}

static void listenToPhone(bool enabled) {
    os_unfair_lock_lock(&audioLock);
    pendingCount = 0;
    listening = enabled;
    os_unfair_lock_unlock(&audioLock);
}

static CMAudioFormatDescriptionRef pcmFormat(void) {
    AudioStreamBasicDescription pcm = {
        .mSampleRate = sampleRate, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagsNativeFloatPacked,
        .mBytesPerPacket = bytesPerFrame, .mFramesPerPacket = 1,
        .mBytesPerFrame = bytesPerFrame, .mChannelsPerFrame = 2, .mBitsPerChannel = 32
    };
    CMAudioFormatDescriptionRef format = NULL;
    CMAudioFormatDescriptionCreate(NULL, &pcm, 0, NULL, 0, NULL, NULL, &format);
    return format;
}

// VideoToolbox already supplies NV12. Keep the software decoder fallback at
// source resolution too, interleaving its separate U and V planes.
static CVPixelBufferRef copyPixels(const AVFrame *f) {
    if (f->format == AV_PIX_FMT_VIDEOTOOLBOX)
        return CVPixelBufferRetain((CVPixelBufferRef)f->data[3]);
    if (f->format != AV_PIX_FMT_YUV420P && f->format != AV_PIX_FMT_YUVJ420P)
        return NULL;

    CVPixelBufferRef buffer = NULL;
    OSType format = f->color_range == AVCOL_RANGE_JPEG || f->format == AV_PIX_FMT_YUVJ420P
        ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    if (CVPixelBufferCreate(NULL, f->width, f->height, format, NULL, &buffer))
        return NULL;
    if (CVPixelBufferLockBaseAddress(buffer, 0)) {
        CVPixelBufferRelease(buffer);
        return NULL;
    }
    for (int plane = 0; plane < 2; ++plane) {
        uint8_t *dst = CVPixelBufferGetBaseAddressOfPlane(buffer, plane);
        for (int y = 0; y < (f->height >> plane); ++y) {
            if (!plane) {
                memcpy(dst, f->data[0] + y * f->linesize[0], f->width);
            } else {
                for (int x = 0; x < f->width / 2; ++x) {
                    dst[2*x] = f->data[1][y * f->linesize[1] + x];
                    dst[2*x+1] = f->data[2][y * f->linesize[2] + x];
                }
            }
            dst += CVPixelBufferGetBytesPerRowOfPlane(buffer, plane);
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return buffer;
}

static NSURL *destination(NSString *ext, NSError **error) {
    // Read on each action so changing folders doesn't restart active sessions.
#ifdef CAPTURE_TEST
    NSString *path = NSFileManager.defaultManager.currentDirectoryPath;
#else
    CFStringRef domain = CFSTR("io.github.uncomplicated-scrcpy");
    CFPreferencesAppSynchronize(domain);
    NSString *path = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("captureFolder"), domain));
#endif
    NSURL *folder = path ? [NSURL fileURLWithPath:path isDirectory:YES] :
        [[[NSFileManager.defaultManager URLsForDirectory:NSMoviesDirectory
            inDomains:NSUserDomainMask] firstObject] URLByAppendingPathComponent:@"Uncomplicated Scrcpy"];
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder
        withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    NSDateFormatter *date = [NSDateFormatter new];
    date.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    date.dateFormat = @"yyyy-MM-dd HH.mm.ss";
    NSString *name = [NSString stringWithFormat:@"%@ %@.%@", [date stringFromDate:NSDate.date],
                      [NSUUID.UUID.UUIDString substringToIndex:8], ext];
    return [folder URLByAppendingPathComponent:name];
}

// Share the final URL over the existing session pipe. URL escaping keeps
// spaces, Unicode and even line breaks in folder names on a single line.
static void captureSaved(NSURL *url) {
    fprintf(stderr, "\nUSCRCPY_CAPTURE %s\n", url.absoluteString.UTF8String);
}

// The accessory grows to the actual titlebar height. Keep the visible capsule
// inset while letting both buttons use the full height as their hit target.
@interface CaptureBar : NSView
@end

@implementation CaptureBar
- (void)drawRect:(NSRect)dirtyRect {
    NSRect pill = NSInsetRect(self.bounds, 0, 3);
    pill.size.width -= 8;
    CGFloat radius = NSHeight(pill) / 2;
    [[NSColor.labelColor colorWithAlphaComponent:0.075] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:radius yRadius:radius] fill];
}
@end

// Match record.circle's ring and solid center without the extra flash detail.
static NSImage *screenshotIcon(void) {
    NSImage *icon = [NSImage imageWithSize:NSMakeSize(18, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSBezierPath *body = [NSBezierPath bezierPath];
        [body moveToPoint:NSMakePoint(3.5, 13)];
        [body lineToPoint:NSMakePoint(5, 13)];
        [body curveToPoint:NSMakePoint(7.5, 15) controlPoint1:NSMakePoint(6.3, 13) controlPoint2:NSMakePoint(6, 15)];
        [body lineToPoint:NSMakePoint(10.5, 15)];
        [body curveToPoint:NSMakePoint(13, 13) controlPoint1:NSMakePoint(12, 15) controlPoint2:NSMakePoint(11.7, 13)];
        [body appendBezierPathWithArcFromPoint:NSMakePoint(17, 13) toPoint:NSMakePoint(17, 7) radius:2.5];
        [body appendBezierPathWithArcFromPoint:NSMakePoint(17, 1.5) toPoint:NSMakePoint(9, 1.5) radius:2.5];
        [body appendBezierPathWithArcFromPoint:NSMakePoint(1, 1.5) toPoint:NSMakePoint(1, 7) radius:2.5];
        [body appendBezierPathWithArcFromPoint:NSMakePoint(1, 13) toPoint:NSMakePoint(3.5, 13) radius:2.5];
        [body closePath];
        body.lineWidth = 1.5;
        [body stroke];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.25, 4.5, 5.5, 5.5)] fill];
        return YES;
    }];
    icon.template = YES;
    return icon;
}

@interface CaptureButton : NSButton
- (void)showSymbol:(NSString *)name label:(NSString *)label;
@end

@implementation CaptureButton
- (void)showSymbol:(NSString *)name label:(NSString *)label {
    NSImage *symbol = [NSImage imageWithSystemSymbolName:name accessibilityDescription:label];
    NSImageSymbolConfiguration *style = [NSImageSymbolConfiguration
        configurationWithPointSize:15 weight:NSFontWeightMedium];
    [self showImage:[symbol imageWithSymbolConfiguration:style] label:label];
}

- (void)showImage:(NSImage *)image label:(NSString *)label {
    if (self.image && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        CATransition *fade = [CATransition animation];
        fade.type = kCATransitionFade;
        fade.duration = 0.16;
        [self.layer addAnimation:fade forKey:@"symbol"];
    }
    self.image = image;
    self.accessibilityLabel = label;
}

- (void)resetScreenshot {
    [self showImage:screenshotIcon() label:@"Take Screenshot"];
}

- (void)confirmScreenshot {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(resetScreenshot) object:nil];
    [self showSymbol:@"checkmark" label:@"Screenshot Saved"];
    [self performSelector:@selector(resetScreenshot) withObject:nil afterDelay:0.8];
}
@end

// Set a variable-rate HEVC budget from the decoded frame size, independent
// of the phone's streaming bitrate. Adjacent 60 fps frames share more detail.
static NSInteger recordingBitRate(int width, int height, int fps) {
    double bitsPerPixelPerSecond = fps == 30 ? 1.4 : 2.0;
    return (NSInteger)fmin(8000000, fmax(600000, (double)width * height * bitsPerPixelPerSecond));
}

@interface MirrorCapture : NSObject {
    CaptureButton *_record;
    NSTitlebarAccessoryViewController *_controls;
    AVFrame *_latest;
    AVAssetWriter *_writer;
    AVAssetWriterInput *_audio;
    CMAudioFormatDescriptionRef _format;
    int64_t _audioPosition;
    float _samples[capacity * 2];
    AVAssetWriterInputPixelBufferAdaptor *_adaptor;
    dispatch_source_t _timer;
    dispatch_queue_t _queue;
    int _fps;
    double _start;
    int64_t _last;
    BOOL _failed;
}
@end

@implementation MirrorCapture
- (instancetype)initWithWindow:(NSWindow *)window {
    if (!(self = [super init])) return nil;
    _fps = [NSProcessInfo.processInfo.arguments containsObject:@"--max-fps=30"] ? 30 : 60;
    _queue = dispatch_queue_create("mirror.capture", DISPATCH_QUEUE_SERIAL);
    _controls = [NSTitlebarAccessoryViewController new];
    _controls.layoutAttribute = NSLayoutAttributeRight;
    _controls.view = [[CaptureBar alloc] initWithFrame:NSMakeRect(0, 0, 84, 32)];
    _record = [[CaptureButton alloc] initWithFrame:NSMakeRect(0, 0, 38, 32)];
    _record.action = @selector(toggle);
    [self updateRecordButton];
    CaptureButton *shot = [[CaptureButton alloc] initWithFrame:NSMakeRect(38, 0, 38, 32)];
    shot.action = @selector(screenshot:);
    shot.contentTintColor = NSColor.labelColor;
    shot.toolTip = @"Take Screenshot";
    [shot resetScreenshot];
    for (CaptureButton *button in @[_record, shot]) {
        button.target = self;
        button.bordered = NO;
        button.title = @"";
        button.imagePosition = NSImageOnly;
        button.wantsLayer = YES;
        button.autoresizingMask = NSViewHeightSizable;
        [_controls.view addSubview:button];
    }
    [window addTitlebarAccessoryViewController:_controls];
    return self;
}

- (void)updateRecordButton {
    _record.toolTip = _writer ? @"Stop Recording" : @"Record Screen";
    [_record showSymbol:_writer ? @"stop.circle.fill" : @"record.circle" label:_record.toolTip];
    _record.contentTintColor = _writer ? NSColor.systemRedColor : NSColor.labelColor;
}

- (void)report:(NSError *)error {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Couldn’t save capture";
    alert.informativeText = error.localizedDescription ?: @"The video frame could not be encoded.";
    [alert runModal];
}

- (void)accept:(const AVFrame *)frame {
    // An MP4 track has fixed dimensions. Finish before replacing the last
    // frame on rotation or a device resolution change.
    if (_writer && (_latest->width != frame->width || _latest->height != frame->height))
        [self stop];
    AVFrame *next = av_frame_clone(frame);
    if (!next) return;
    @synchronized (self) {
        av_frame_free(&_latest);
        _latest = next;
    }
}

- (void)screenshot:(CaptureButton *)button {
    NSError *error = nil;
    NSURL *url = destination(@"png", &error);
    CVPixelBufferRef pixels = _latest ? copyPixels(_latest) : NULL;
    if (!url || !pixels) {
        CVPixelBufferRelease(pixels);
        return [self report:error];
    }
    CIImage *image = [CIImage imageWithCVPixelBuffer:pixels];
    CVPixelBufferRelease(pixels);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    BOOL ok = [[CIContext context] writePNGRepresentationOfImage:image toURL:url
        format:kCIFormatRGBA8 colorSpace:space options:@{} error:&error];
    CGColorSpaceRelease(space);
    if (!ok) [self report:error];
    else {
        captureSaved(url);
        [button confirmScreenshot];
    }
}

- (void)toggle {
    if (_writer) return [self stop];
    if (!_latest) return [self report:nil];
    NSError *error = nil;
    NSURL *url = destination(@"mp4", &error);
    AVAssetWriter *writer = url ? [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:&error] : nil;
    if (!writer) return [self report:error];
    NSDictionary *settings = @{
        AVVideoCodecKey: AVVideoCodecTypeHEVC,
        AVVideoWidthKey: @(_latest->width), AVVideoHeightKey: @(_latest->height),
        AVVideoCompressionPropertiesKey: @{
            AVVideoExpectedSourceFrameRateKey: @(_fps),
            AVVideoAverageBitRateKey: @(recordingBitRate(_latest->width, _latest->height, _fps)),
            AVVideoMaxKeyFrameIntervalDurationKey: @3
        }
    };
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                                  outputSettings:settings];
    input.expectsMediaDataInRealTime = YES;
    if (![writer canAddInput:input]) return [self report:writer.error];
    [writer addInput:input];
    if (![NSProcessInfo.processInfo.arguments containsObject:@"--no-audio"]) {
        if (!_format) _format = pcmFormat();
        if (!_format) return [self report:nil];
        _audio = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
            outputSettings:@{AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @(sampleRate),
                             AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @160000}
            sourceFormatHint:_format];
        _audio.expectsMediaDataInRealTime = YES;
        if (![writer canAddInput:_audio]) return [self report:writer.error];
        [writer addInput:_audio];
    }
    _adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
                                                                             sourcePixelBufferAttributes:nil];
    if (![writer startWriting]) return [self report:writer.error];
    [writer startSessionAtSourceTime:kCMTimeZero];
    _writer = writer;
    [self updateRecordButton];
    _last = -1;
    _failed = NO;
    _start = NSProcessInfo.processInfo.systemUptime;
    _audioPosition = 0;
    listenToPhone(_audio != nil);
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / _fps, NSEC_PER_MSEC);
    dispatch_source_set_event_handler(_timer, ^{ @autoreleasepool { [self tick]; } });
    dispatch_resume(_timer);
}

// Keep consecutive samples contiguous. Re-anchor to the video clock after
// a playback interruption, or if the phone starts sending audio late.
- (BOOL)appendAudio {
    if (!_audio.readyForMoreMediaData) return YES;
    os_unfair_lock_lock(&audioLock);
    uint32_t frames = pendingCount;
    memcpy(_samples, pending, frames * bytesPerFrame);
    pendingCount = 0;
    os_unfair_lock_unlock(&audioLock);
    if (!frames) return YES;

    int64_t now = llround((NSProcessInfo.processInfo.systemUptime - _start) * sampleRate);
    if (now - frames > _audioPosition + sampleRate / 10) _audioPosition = now - frames;
    CMBlockBufferRef block = NULL;
    CMSampleBufferRef buffer = NULL;
    size_t bytes = frames * bytesPerFrame;
    CMSampleTimingInfo timing = { CMTimeMake(1, sampleRate),
        CMTimeMake(_audioPosition, sampleRate), kCMTimeInvalid };
    size_t size = bytesPerFrame;
    BOOL ok = CMBlockBufferCreateWithMemoryBlock(NULL, NULL, bytes, NULL, NULL, 0, bytes, 0, &block) == 0
        && CMBlockBufferReplaceDataBytes(_samples, block, 0, bytes) == 0
        && CMSampleBufferCreateReady(NULL, block, _format, frames, 1, &timing, 1, &size, &buffer) == 0
        && [_audio appendSampleBuffer:buffer];
    if (buffer) CFRelease(buffer);
    if (block) CFRelease(block);
    _audioPosition += frames;
    return ok;
}

// Android sends no new frames on a static screen. Sample the latest frame on
// a fixed clock, preserving elapsed time even under encoder backpressure.
- (void)tick {
    int64_t index = llround((NSProcessInfo.processInfo.systemUptime - _start) * _fps);
    if (index <= _last) return;
    if (_writer.status == AVAssetWriterStatusWriting && [self appendAudio]) {
        if (!_adaptor.assetWriterInput.readyForMoreMediaData) return;
        AVFrame *frame;
        @synchronized (self) { frame = av_frame_clone(_latest); }
        CVPixelBufferRef pixels = frame ? copyPixels(frame) : NULL;
        av_frame_free(&frame);
        BOOL ok = pixels && [_adaptor appendPixelBuffer:pixels withPresentationTime:CMTimeMake(index, _fps)];
        CVPixelBufferRelease(pixels);
        if (ok) {
            _last = index;
            return;
        }
    }
    dispatch_source_cancel(_timer);
    _failed = YES;
    AVAssetWriter *failed = _writer;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_writer == failed) [self stop];
    });
}

- (void)stop {
    if (!_writer) return;
    dispatch_source_cancel(_timer);
    dispatch_sync(_queue, ^{
        if (![self appendAudio]) self->_failed = YES;
        listenToPhone(false);
    });
    _timer = nil;
    // scrcpy can exit immediately after this callback. Wait for the MP4 trailer.
    if (_last >= 0 && _writer.status == AVAssetWriterStatusWriting) {
        [_writer endSessionAtSourceTime:CMTimeMake(_last + 1, _fps)];
        [_adaptor.assetWriterInput markAsFinished];
        [_audio markAsFinished];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [_writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    } else if (_writer.status == AVAssetWriterStatusWriting) {
        [_writer cancelWriting];
    }
    AVAssetWriter *writer = _writer;
    _writer = nil;
    _adaptor = nil;
    _audio = nil;
    [self updateRecordButton];
    if (_failed || writer.status != AVAssetWriterStatusCompleted) [self report:writer.error];
    else captureSaved(writer.outputURL);
}

- (void)close {
    [self stop];
    if (_format) CFRelease(_format);
    [_controls removeFromParentViewController];
    av_frame_free(&_latest);
}
@end

static MirrorCapture *capture;

void capture_frame(SDL_Window *window, const AVFrame *frame) {
    @autoreleasepool {
        if (!capture) {
            NSWindow *native = (__bridge NSWindow *)SDL_GetPointerProperty(
                SDL_GetWindowProperties(window), SDL_PROP_WINDOW_COCOA_WINDOW_POINTER, NULL);
            if (native) capture = [[MirrorCapture alloc] initWithWindow:native];
        }
        [capture accept:frame];
    }
}

void capture_close(void) {
    @autoreleasepool {
        [capture close];
        capture = nil;
    }
}
