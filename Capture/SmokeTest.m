// Run via scripts/test-capture.sh after building the app.
#define CAPTURE_TEST
#import "Capture.m"

static void releasePixels(void *opaque, uint8_t *data) {
    CVPixelBufferRelease(opaque);
}

int main(void) {
    @autoreleasepool {
        if (recordingBitRate(720, 1600, 60) != 2304000 ||
            recordingBitRate(720, 1600, 30) >= recordingBitRate(720, 1600, 60) ||
            recordingBitRate(2160, 3840, 60) != 8000000 ||
            recordingBitRate(320, 480, 30) != 600000) return 5;
        if (!SDL_Init(SDL_INIT_VIDEO)) return 1;
        SDL_Window *window = SDL_CreateWindow("Test", 240, 360, SDL_WINDOW_HIDDEN);
        AVFrame *frame = av_frame_alloc();
        frame->width = 720;
        frame->height = 1280;
        frame->format = AV_PIX_FMT_YUV420P;
        if (av_frame_get_buffer(frame, 32)) return 2;
        for (int i = 0; i < 3; i++)
            memset(frame->data[i], 128, frame->linesize[i] * (i ? 640 : 1280));

        // Simulate a VideoToolbox frame backed by a retained NV12 buffer.
        if (getenv("TEST_NV12")) {
            CVPixelBufferRef pixels = copyPixels(frame);
            av_frame_unref(frame);
            frame->format = AV_PIX_FMT_VIDEOTOOLBOX;
            frame->width = 720;
            frame->height = 1280;
            frame->data[3] = (uint8_t *)pixels;
            frame->buf[0] = av_buffer_create(frame->data[3], 1, releasePixels, pixels, 0);
        }
        capture_frame(window, frame);
        NSWindow *native = (__bridge NSWindow *)SDL_GetPointerProperty(
            SDL_GetWindowProperties(window), SDL_PROP_WINDOW_COCOA_WINDOW_POINTER, NULL);
        NSArray *buttons = native.titlebarAccessoryViewControllers.lastObject.view.subviews;
        if (buttons.count != 2) return 3;
        [native.contentView.superview layoutSubtreeIfNeeded];
        CGFloat center = (NSHeight(native.frame) + NSMaxY(native.contentLayoutRect)) / 2;
        for (NSButton *button in buttons) {
            NSRect rect = [button convertRect:button.bounds toView:nil];
            if (!button.image || fabs(NSMidY(rect) - center) > 0.5) return 4;
        }
        for (NSButton *button in buttons) [button performClick:nil];
        float tone[480 * 2];
        for (int i = 0; i < 480; i++)
            tone[2*i] = tone[2*i+1] = 0.5f * sin(2 * M_PI * 1000 * i / sampleRate);
        for (int i = 0; i < 100; i++) {
            capture_audio(tone, 480);
            SDL_Delay(10);
        }
        if (getenv("TEST_NV12")) [buttons.firstObject performClick:nil];
        capture_close();
        av_frame_free(&frame);
        SDL_DestroyWindow(window);
        SDL_Quit();
    }
}
