//
//  GLResolution.h
//  GameLink
//
//  Stream sizes: the 16:9 presets plus "Native" sizes at the device's own
//  shape (iPad: the whole screen; iPhone: the landscape area beside the
//  Dynamic Island or notch; Mac: the screen), each also at three quarters and half size.
//  Sizes are in pixels, landscape, even (the encoder needs even sizes).
//  The host makes its virtual display at whatever size is asked for.
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif

NS_ASSUME_NONNULL_BEGIN

// Settings key holding the chosen choice's identifier ("native", "native-75",
// "native-50", "720p", "1080p", "4K"). GLWidth / GLHeight hold its size; for a
// Native choice the size is worked out again before each stream.
extern NSString* const kGLResolution;

@interface GLResolutionChoice : NSObject
@property (nonatomic, readonly, copy) NSString* identifier;
@property (nonatomic, readonly, copy) NSString* title;  // "Native · 2732 × 2048"
@property (nonatomic, readonly) NSInteger width;
@property (nonatomic, readonly) NSInteger height;
@property (nonatomic, readonly) BOOL isNative;
@end

// Nearest even number, at least 2.
NSInteger GLEvenPixels(double value);

// The Native stream size: screenPixels in either orientation, turned
// landscape; sideInsetPixels is taken off both short edges (the island side
// and its mirror); the long side is capped at maxLongSide (0 = no cap),
// keeping the shape. Zero size if screenPixels is empty.
CGSize GLNativeStreamSize(CGSize screenPixels, double sideInsetPixels, NSInteger maxLongSide);

// The Mac display's pixels for Native: the native mode (else the largest
// mode), or the slightly shorter mode at the same width that a notched
// MacBook offers (the area below the notch). modes hold CGSize values.
CGSize GLMacPanelSize(CGSize native, NSArray<NSValue*>* modes);

// native scaled by scale (0..1], both sides even.
CGSize GLScaledStreamSize(CGSize native, double scale);

// The choices for a device: Native, Native ¾ and Native ½ when native is
// not empty (a scaled one is left out when it is smaller than 640 × 360 or
// equals a preset), then 720p, 1080p and 4K (4K only with allow4K).
NSArray<GLResolutionChoice*>* GLResolutionChoices(CGSize native, BOOL allow4K);

// The choice with identifier; else the one with the saved size; else the
// 16:9 preset nearest the saved height (1080p when nothing is saved).
GLResolutionChoice* GLResolutionPick(NSArray<GLResolutionChoice*>* choices, NSString* _Nullable identifier,
                                     NSInteger savedWidth, NSInteger savedHeight);

// The size to stream at for the saved settings: a Native choice recomputed
// for native (falling back to the saved size when native is empty), else the
// saved size, else 1920 × 1080.
CGSize GLResolutionStreamSize(NSString* _Nullable identifier, NSInteger savedWidth, NSInteger savedHeight, CGSize native);

// Default bitrate in kbps: 10 Mbps per 1080p's worth of pixels at 30 FPS
// (at least 5 Mbps), more for higher frame rates, at most 100 Mbps.
NSInteger GLDefaultBitrateKbps(NSInteger width, NSInteger height, NSInteger fps);

#if TARGET_OS_IPHONE
// The Native size for this device, worked out from window's screen and safe
// area (main thread; window may be nil). Zero size on Apple TV. Also
// remembered for GLLastNativeStreamSize.
CGSize GLNativeStreamSizeForWindow(UIWindow* _Nullable window);
// The last size GLNativeStreamSizeForWindow found (any thread).
CGSize GLLastNativeStreamSize(void);
#endif

NS_ASSUME_NONNULL_END
