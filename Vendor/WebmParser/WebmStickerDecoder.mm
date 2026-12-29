// Adapted from Shiiru, Copyright 2026 Alan Ye, GPL-2.0-or-later.
// Modified 2026-12-29 to bound WebM reads and reduce peak frame memory.
#import "WebmStickerDecoder.h"
#include "vpx/vpx_decoder.h"
#include "vpx/vp8dx.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

@implementation WebmStickerFrame

- (instancetype)initWithImage:(CGImageRef)image duration:(NSTimeInterval)duration {
    if (self = [super init]) {
        _image = CGImageRetain(image);
        _duration = duration;
    }
    return self;
}

- (void)dealloc {
    CGImageRelease(_image);
}

@end

namespace {

constexpr uint64_t kEBML = 0x1A45DFA3, kSegment = 0x18538067, kInfo = 0x1549A966;
constexpr uint64_t kTimecodeScale = 0x2AD7B1, kTracks = 0x1654AE6B, kTrackEntry = 0xAE;
constexpr uint64_t kTrackNumber = 0xD7, kCodecID = 0x86, kCluster = 0x1F43B675;
constexpr uint64_t kTimecode = 0xE7, kSimpleBlock = 0xA3, kBlockGroup = 0xA0, kBlock = 0xA1;
constexpr uint64_t kBlockAdditions = 0x75A1, kBlockMore = 0xA6, kBlockAddID = 0xEE, kBlockAdditional = 0xA5;

// A child can only read bytes that belong to its parent. The parent advances
// past the entire element even when the caller ignores its contents.
struct Reader {
    const uint8_t *data = nullptr;
    size_t size = 0;

    bool varint(uint64_t &value, bool id, bool *unknown = nullptr) {
        if (!size || !data[0]) return false;
        unsigned length = 1;
        while (!(data[0] & (0x80 >> (length - 1)))) ++length;
        if (length > size || (id && length > 4)) return false;
        value = id ? data[0] : (data[0] & (0xff >> length));
        for (unsigned i = 1; i < length; ++i) value = (value << 8) | data[i];
        if (unknown) *unknown = value == (uint64_t(1) << (7 * length)) - 1;
        data += length;
        size -= length;
        return true;
    }

    bool next(uint64_t &id, Reader &child) {
        uint64_t length;
        bool unknown;
        if (!varint(id, true) || !varint(length, false, &unknown)) return false;
        if (unknown) {
            if (id != kSegment && id != kCluster) return false;
            length = size;
        }
        if (length > size) return false;
        child = {data, static_cast<size_t>(length)};
        data += length;
        size -= length;
        return true;
    }

    bool integer(uint64_t &value) const {
        if (!size || size > 8) return false;
        value = 0;
        for (size_t i = 0; i < size; ++i) value = (value << 8) | data[i];
        return true;
    }
};

struct Packet {
    Reader color, alpha;
    double timestamp = 0;
};

struct Video {
    uint64_t track = 0;
    bool vp8 = false;
    uint64_t timeScale = 1'000'000;
    std::vector<Packet> packets;
};

bool readTracks(Reader tracks, Video &video) {
    Reader entry, field;
    uint64_t id;
    while (tracks.size) {
        if (!tracks.next(id, entry)) return false;
        if (id != kTrackEntry) continue;
        uint64_t number = 0;
        Reader codec;
        while (entry.size) {
            if (!entry.next(id, field)) return false;
            if (id == kTrackNumber && !field.integer(number)) return false;
            if (id == kCodecID) codec = field;
        }
        if (number && codec.size == 5 && !memcmp(codec.data, "V_VP", 4) &&
            (codec.data[4] == '8' || codec.data[4] == '9')) {
            video.track = number;
            video.vp8 = codec.data[4] == '8';
            return true;
        }
    }
    return false;
}

bool readBlockGroup(Reader group, Reader &block, Reader &alpha) {
    uint64_t id;
    Reader field, more, addition;
    while (group.size) {
        if (!group.next(id, field)) return false;
        if (id == kBlock) block = field;
        if (id != kBlockAdditions) continue;
        while (field.size) {
            if (!field.next(id, more)) return false;
            if (id != kBlockMore) continue;
            uint64_t addID = 1;
            Reader candidate;
            while (more.size) {
                if (!more.next(id, addition)) return false;
                if (id == kBlockAddID && !addition.integer(addID)) return false;
                if (id == kBlockAdditional) candidate = addition;
            }
            if (addID == 1) alpha = candidate;
        }
    }
    return block.size > 0;
}

bool readCluster(Reader cluster, Video &video) {
    uint64_t id, base = 0;
    Reader field;
    while (cluster.size) {
        if (!cluster.next(id, field)) return false;
        if (id == kTimecode) {
            if (!field.integer(base)) return false;
            continue;
        }
        Packet packet;
        Reader block;
        if (id == kSimpleBlock) block = field;
        else if (id == kBlockGroup) {
            if (!readBlockGroup(field, block, packet.alpha)) return false;
        } else continue;

        uint64_t track;
        if (!block.varint(track, false) || block.size <= 3) return false;
        if (track != video.track) continue;
        if (block.data[2] & 0x06) return false; // Lacing is not used by video stickers.
        const int16_t delta = int16_t((block.data[0] << 8) | block.data[1]);
        packet.timestamp = (double(base) + delta) * double(video.timeScale) / 1e9;
        packet.color = {block.data + 3, block.size - 3};
        // Telegram permits at most three seconds at 30 fps. Allow some encoder overhead.
        if (video.packets.size() >= 120) return false;
        video.packets.push_back(packet);
    }
    return true;
}

bool parseWebm(Reader file, Video &video) {
    uint64_t id;
    Reader element;
    if (!file.next(id, element) || id != kEBML) return false;
    while (file.size) {
        Reader segment;
        if (!file.next(id, segment)) return false;
        if (id != kSegment) continue;
        while (segment.size) {
            if (!segment.next(id, element)) return false;
            if (id == kInfo) {
                Reader field;
                while (element.size) {
                    if (!element.next(id, field)) return false;
                    if (id == kTimecodeScale && (!field.integer(video.timeScale) || !video.timeScale)) return false;
                }
            } else if (id == kTracks) {
                if (!readTracks(element, video)) return false;
            } else if (id == kCluster) {
                if (!video.track || !readCluster(element, video)) return false;
            }
        }
        return !video.packets.empty();
    }
    return false;
}

struct Decoder {
    vpx_codec_ctx_t ctx {};
    bool ready = false;

    bool init(vpx_codec_iface_t *iface) {
        ready = vpx_codec_dec_init(&ctx, iface, nullptr, 0) == VPX_CODEC_OK;
        return ready;
    }

    vpx_image_t *decode(Reader packet) {
        if (vpx_codec_decode(&ctx, packet.data, (unsigned int)packet.size, nullptr, 0) != VPX_CODEC_OK)
            return nullptr;
        vpx_codec_iter_t iter = nullptr;
        auto image = vpx_codec_get_frame(&ctx, &iter);
        if (!image || image->fmt != VPX_IMG_FMT_I420 || !image->d_w || !image->d_h ||
            image->d_w > 512 || image->d_h > 512) return nullptr;
        return image;
    }

    ~Decoder() {
        if (ready) vpx_codec_destroy(&ctx);
    }
};

CGImageRef CreateImage(const vpx_image_t *color, const vpx_image_t *alpha, int maxSide) {
    const int width = (int)color->d_w, height = (int)color->d_h;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGBitmapInfo info = kCGImageAlphaPremultipliedLast | kCGBitmapByteOrderDefault;
    CGContextRef context = CGBitmapContextCreate(nullptr, width, height, 8, width * 4, space, info);
    if (!context) { CGColorSpaceRelease(space); return nullptr; }
    auto rgba = static_cast<uint8_t *>(CGBitmapContextGetData(context));
    for (int y = 0; y < height; ++y) {
        const uint8_t *yRow = color->planes[VPX_PLANE_Y] + y * color->stride[VPX_PLANE_Y];
        const uint8_t *uRow = color->planes[VPX_PLANE_U] + (y >> 1) * color->stride[VPX_PLANE_U];
        const uint8_t *vRow = color->planes[VPX_PLANE_V] + (y >> 1) * color->stride[VPX_PLANE_V];
        const uint8_t *aRow = alpha ? alpha->planes[VPX_PLANE_Y] + y * alpha->stride[VPX_PLANE_Y] : nullptr;
        uint8_t *out = rgba + y * width * 4;
        for (int x = 0; x < width; ++x) {
            const int c = yRow[x] - 16, d = uRow[x >> 1] - 128, e = vRow[x >> 1] - 128;
            auto clamp = [](int v) { return std::max(0, std::min(255, v)); };
            const uint8_t a = aRow ? aRow[x] : 255;
            out[x * 4 + 0] = clamp((298 * c + 409 * e + 128) >> 8) * a / 255;
            out[x * 4 + 1] = clamp((298 * c - 100 * d - 208 * e + 128) >> 8) * a / 255;
            out[x * 4 + 2] = clamp((298 * c + 516 * d + 128) >> 8) * a / 255;
            out[x * 4 + 3] = a;
        }
    }
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (image && std::max(width, height) > maxSide) {
        const double scale = double(maxSide) / std::max(width, height);
        const int w = std::max(1, int(std::round(width * scale)));
        const int h = std::max(1, int(std::round(height * scale)));
        context = CGBitmapContextCreate(nullptr, w, h, 8, 0, space, info);
        if (context) {
            CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
            CGContextDrawImage(context, CGRectMake(0, 0, w, h), image);
        }
        CGImageRelease(image);
        image = context ? CGBitmapContextCreateImage(context) : nullptr;
        if (context) CGContextRelease(context);
    }
    CGColorSpaceRelease(space);
    return image;
}

} // namespace

@implementation WebmStickerDecoder

+ (nullable NSArray<WebmStickerFrame *> *)decodeFramesAtPath:(NSString *)path
                                                   maxFrames:(NSInteger)maxFrames
                                                     maxSide:(NSInteger)maxSide {
    NSData *file = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!file.length || file.length > 1024 * 1024 || maxFrames < 1 || maxSide < 1) return nil;
    Video video;
    if (!parseWebm({static_cast<const uint8_t *>(file.bytes), file.length}, video)) return nil;
    auto iface = video.vp8 ? vpx_codec_vp8_dx() : vpx_codec_vp9_dx();
    Decoder colorDecoder, alphaDecoder;
    if (!colorDecoder.init(iface) || !alphaDecoder.init(iface)) return nil;

    const size_t count = video.packets.size();
    const double span = video.packets.back().timestamp - video.packets.front().timestamp;
    const double duration = span > 0 ? std::min(3.0, span * count / (count - 1)) : count / 30.0;
    const size_t samples = std::min({count, size_t(maxFrames), std::max(size_t(2), size_t(std::round(duration * 20)))});
    NSMutableArray<WebmStickerFrame *> *frames = [NSMutableArray arrayWithCapacity:samples];
    for (size_t i = 0; i < count; ++i) {
        const Packet &packet = video.packets[i];
        auto color = colorDecoder.decode(packet.color);
        if (!color) return nil;
        auto alpha = packet.alpha.size ? alphaDecoder.decode(packet.alpha) : nullptr;
        if (packet.alpha.size && (!alpha || alpha->d_w != color->d_w || alpha->d_h != color->d_h)) return nil;

        // Interframes still need to pass through libvpx. Only convert and keep selected frames.
        if (i != frames.count * count / samples) continue;
        CGImageRef image = CreateImage(color, alpha, int(std::min<NSInteger>(512, maxSide)));
        if (!image) return nil;
        [frames addObject:[[WebmStickerFrame alloc] initWithImage:image duration:duration / samples]];
        CGImageRelease(image);
    }
    return frames;
}

@end
