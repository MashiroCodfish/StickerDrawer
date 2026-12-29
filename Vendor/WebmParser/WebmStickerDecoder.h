// Adapted from Shiiru, Copyright 2026 Alan Ye, GPL-2.0-or-later.
// Modified 2026-12-29 to sample and scale during decoding.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@interface WebmStickerFrame : NSObject
@property (nonatomic, readonly) CGImageRef image;
@property (nonatomic, readonly) NSTimeInterval duration;
@end

@interface WebmStickerDecoder : NSObject
+ (nullable NSArray<WebmStickerFrame *> *)decodeFramesAtPath:(NSString *)path
                                                   maxFrames:(NSInteger)maxFrames
                                                     maxSide:(NSInteger)maxSide;
@end

NS_ASSUME_NONNULL_END
