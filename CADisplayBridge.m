#import "CADisplayBridge.h"
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

static id BDCallObject(id obj, NSString *selectorName) {
    if (!obj) return nil;
    SEL sel = NSSelectorFromString(selectorName);
    if (![obj respondsToSelector:sel]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    } @catch (NSException *e) {
        return nil;
    }
}

static id BDValue(id obj, NSString *key) {
    if (!obj) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (NSException *e) {
        return nil;
    }
}

NSArray *BDCADisplays(void) {
    Class cls = NSClassFromString(@"CADisplay");
    id displays = BDCallObject((id)cls, @"displays");
    return [displays isKindOfClass:[NSArray class]] ? displays : @[];
}

id BDCADisplayWithID(uint32_t displayID) {
    for (id display in BDCADisplays()) {
        NSNumber *value = BDValue(display, @"displayId");
        if (value.unsignedIntValue == displayID) return display;
    }
    return nil;
}

uint32_t BDCADisplayID(id display) {
    return [BDValue(display, @"displayId") unsignedIntValue];
}

NSString *BDCADisplayName(id display) {
    for (NSString *key in @[@"productName", @"name", @"deviceName"]) {
        id value = BDValue(display, key);
        if ([value isKindOfClass:[NSString class]] && [value length] > 0) return value;
    }
    return @"";
}

NSArray *BDCADisplayModes(id display) {
    id modes = BDValue(display, @"availableModes");
    return [modes isKindOfClass:[NSArray class]] ? modes : @[];
}

id BDCADisplayCurrentMode(id display) {
    return BDValue(display, @"currentMode");
}

uint64_t BDCADisplayModeID(id mode) {
    return [BDValue(mode, @"internalRepresentation") unsignedLongLongValue];
}

NSString *BDCADisplayModeDescription(id mode) {
    return [mode description] ?: @"";
}

NSDictionary<NSString *, id> *BDCADisplayModeInfo(id mode) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (!mode) return info;
    NSArray<NSString *> *keys = @[
        @"width", @"height", @"refreshRate", @"colorMode", @"colorModeIsYCbCr",
        @"bitDepth", @"hdrMode", @"colorGamut", @"isVirtual", @"highBandwidth",
        @"preferredScale", @"internalRepresentation", @"maximumSourceWidth",
        @"maximumSourceHeight", @"maximumSourceBandwidth"
    ];
    for (NSString *key in keys) {
        id value = BDValue(mode, key);
        if (value) info[key] = value;
    }
    info[@"description"] = BDCADisplayModeDescription(mode);
    return info;
}

BOOL BDCADisplaySetMode(id display, id mode) {
    if (!display || !mode) return NO;
    SEL sel = NSSelectorFromString(@"setCurrentMode:");
    if (![display respondsToSelector:sel]) return NO;
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(display, sel, mode);
        return YES;
    } @catch (NSException *e) {
        return NO;
    }
}
