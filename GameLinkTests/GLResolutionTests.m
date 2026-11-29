//
//  GLResolutionTests.m
//  GameLinkTests
//

#import <XCTest/XCTest.h>
#import "GLResolution.h"

@interface GLResolutionTests : XCTestCase
@end

@implementation GLResolutionTests

- (NSArray<NSString*>*)titles:(NSArray<GLResolutionChoice*>*)choices {
    return [choices valueForKey:@"title"];
}

- (void)testEvenPixels {
    XCTAssertEqual(GLEvenPixels(1206), 1206);
    XCTAssertEqual(GLEvenPixels(1687.5), 1688);
    XCTAssertEqual(GLEvenPixels(904.5), 904);
    XCTAssertEqual(GLEvenPixels(1023), 1024);
    XCTAssertEqual(GLEvenPixels(0), 2);
}

- (void)testIPadIsTheWholeScreenLandscape {
    // iPad Air 13" (M3): nativeBounds are portrait.
    CGSize native = GLNativeStreamSize(CGSizeMake(2048, 2732), 0, 0);
    XCTAssertEqual(native.width, 2732);
    XCTAssertEqual(native.height, 2048);
    NSArray* titles = [self titles:GLResolutionChoices(native, YES)];
    NSArray* expected = @[ @"Native · 2732 × 2048", @"Native ¾ · 2050 × 1536", @"Native ½ · 1366 × 1024",
                           @"720p · 1280 × 720", @"1080p · 1920 × 1080", @"4K · 3840 × 2160" ];
    XCTAssertEqualObjects(titles, expected);
}

- (void)testIPhoneStaysBesideTheIsland {
    // iPhone 17 Pro: 1206 × 2622 pixels, 62 pt landscape side insets at 3x.
    CGSize native = GLNativeStreamSize(CGSizeMake(1206, 2622), 62 * 3, 0);
    XCTAssertEqual(native.width, 2250);
    XCTAssertEqual(native.height, 1206);
    XCTAssertGreaterThan(native.width / native.height, 16.0 / 9.0);
    NSArray* titles = [self titles:GLResolutionChoices(native, YES)];
    XCTAssertEqualObjects(titles[0], @"Native · 2250 × 1206");
    XCTAssertEqualObjects(titles[1], @"Native ¾ · 1688 × 904");
    XCTAssertEqualObjects(titles[2], @"Native ½ · 1126 × 604");
}

- (void)testMacIsCappedAt3840Wide {
    // 5K display: 3840 × 2160 at most; its half equals 1080p, so it is left out.
    CGSize native = GLNativeStreamSize(CGSizeMake(5120, 2880), 0, 3840);
    XCTAssertEqual(native.width, 3840);
    XCTAssertEqual(native.height, 2160);
    NSArray* ids = [GLResolutionChoices(native, YES) valueForKey:@"identifier"];
    XCTAssertEqualObjects(ids, (@[ @"native", @"native-75", @"720p", @"1080p", @"4K" ]));
    // A 16:10 laptop screen keeps its shape.
    native = GLNativeStreamSize(CGSizeMake(3024, 1964), 0, 3840);
    XCTAssertEqual(native.width, 3024);
    XCTAssertEqual(native.height, 1964);
}

static NSValue* GLSize(CGFloat w, CGFloat h) {
    CGSize size = CGSizeMake(w, h);
    return [NSValue valueWithBytes:&size objCType:@encode(CGSize)];
}

- (void)testMacUsesThePanelBelowTheNotch {
    // MacBook Air 13": native 2560 × 1664, and 2560 × 1600 below the notch.
    NSArray* modes = @[ GLSize(2560, 1600), GLSize(1470, 956), GLSize(2560, 1664), GLSize(1710, 1112) ];
    CGSize panel = GLMacPanelSize(CGSizeMake(2560, 1664), modes);
    XCTAssertEqual(panel.width, 2560);
    XCTAssertEqual(panel.height, 1600);
    // An external display without a notch: its native mode.
    modes = @[ GLSize(5120, 2880), GLSize(2560, 1440), GLSize(3840, 2160) ];
    panel = GLMacPanelSize(CGSizeMake(5120, 2880), modes);
    XCTAssertEqual(panel.width, 5120);
    XCTAssertEqual(panel.height, 2880);
    // No mode marked native: the largest.
    panel = GLMacPanelSize(CGSizeZero, modes);
    XCTAssertEqual(panel.width, 5120);
    // A 16:9 mode at the same width is not a notch.
    modes = @[ GLSize(1920, 1200), GLSize(1920, 1080) ];
    panel = GLMacPanelSize(CGSizeMake(1920, 1200), modes);
    XCTAssertEqual(panel.height, 1200);
}

- (void)testAppleTVHasOnlyThePresets {
    NSArray* ids = [GLResolutionChoices(CGSizeZero, YES) valueForKey:@"identifier"];
    XCTAssertEqualObjects(ids, (@[ @"720p", @"1080p", @"4K" ]));
    ids = [GLResolutionChoices(CGSizeZero, NO) valueForKey:@"identifier"];
    XCTAssertEqualObjects(ids, (@[ @"720p", @"1080p" ]));
}

- (void)testSmallScaledSizesAreLeftOut {
    NSArray* ids = [GLResolutionChoices(CGSizeMake(1000, 700), NO) valueForKey:@"identifier"];
    XCTAssertEqualObjects(ids, (@[ @"native", @"native-75", @"720p", @"1080p" ]));
}

- (void)testPickByIdentifierThenSizeThenHeight {
    NSArray* choices = GLResolutionChoices(CGSizeMake(2732, 2048), YES);
    XCTAssertEqualObjects(GLResolutionPick(choices, @"native-50", 0, 0).identifier, @"native-50");
    // Settings saved before Native existed: by size, then by height.
    XCTAssertEqualObjects(GLResolutionPick(choices, nil, 3840, 2160).identifier, @"4K");
    XCTAssertEqualObjects(GLResolutionPick(choices, nil, 1280, 720).identifier, @"720p");
    XCTAssertEqualObjects(GLResolutionPick(choices, nil, 0, 0).identifier, @"1080p");
    XCTAssertEqualObjects(GLResolutionPick(choices, nil, 2560, 1440).identifier, @"1080p");
    // Native picked on another device: not offered on Apple TV.
    NSArray* tv = GLResolutionChoices(CGSizeZero, NO);
    XCTAssertEqualObjects(GLResolutionPick(tv, @"native", 2732, 2048).identifier, @"1080p");
    XCTAssertEqualObjects(GLResolutionPick(tv, nil, 3840, 2160).identifier, @"1080p");
}

- (void)testStreamSizeRecomputesNative {
    CGSize iPad = CGSizeMake(2360, 1640); // iPad Air 11"
    CGSize size = GLResolutionStreamSize(@"native-75", 2050, 1536, iPad);
    XCTAssertEqual(size.width, 1770);
    XCTAssertEqual(size.height, 1230);
    size = GLResolutionStreamSize(@"native", 2050, 1536, CGSizeZero);
    XCTAssertEqual(size.width, 2050); // native unknown: the saved size
    size = GLResolutionStreamSize(@"1080p", 1920, 1080, iPad);
    XCTAssertEqual(size.width, 1920);
    size = GLResolutionStreamSize(nil, 1279, 719, iPad);
    XCTAssertEqual(size.width, 1280);
    XCTAssertEqual(size.height, 720);
    size = GLResolutionStreamSize(nil, 0, 0, iPad);
    XCTAssertEqual(size.width, 1920);
}

- (void)testBitrateScalesWithPixels {
    // Same as the old table at the presets.
    XCTAssertEqual(GLDefaultBitrateKbps(1280, 720, 30), 5000);
    XCTAssertEqual(GLDefaultBitrateKbps(1920, 1080, 60), 20000);
    XCTAssertEqual(GLDefaultBitrateKbps(3840, 2160, 60), 80000);
    XCTAssertEqual(GLDefaultBitrateKbps(3840, 2160, 120), 100000);
    // Native sizes in between.
    XCTAssertEqual(GLDefaultBitrateKbps(2732, 2048, 60), 54000);
    XCTAssertEqual(GLDefaultBitrateKbps(2250, 1206, 60), 26000);
    XCTAssertEqual(GLDefaultBitrateKbps(2250, 1206, 120), 37000);
    XCTAssertEqual(GLDefaultBitrateKbps(1126, 604, 60), 10000);
}

@end
