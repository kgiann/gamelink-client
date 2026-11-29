//
//  GLAwayVPNViewController.h
//  GameLink
//
//  Settings → Away: GameLink's own IKEv2 VPN into the home network (typed, or
//  imported from an iOS configuration profile) and the bitrate used over a VPN.
//  iPhone, iPad and Mac only.
//

#import <UIKit/UIKit.h>

@interface GLAwayVPNViewController : UIViewController

// A .gamelinkvpn file sent from GameLink on another device (Send to Another
// Device) was opened: offer to add it as this device's away VPN.
+ (void)offerImportOfFileAtURL:(NSURL*)url over:(UIViewController*)root;

@end
