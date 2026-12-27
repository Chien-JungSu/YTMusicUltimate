#import "YTMULibraryChips.h"

// The description is a protocol buffer whose outer messages aren't known. So this looks for the list
// of chips in all of them. A chip is a ChipBarFilterOptions, it has these fields:
enum { kOnSelected = 2, kOnViewAll = 3, kChipKey = 7, kParentKey = 8 };

static NSString *const kDownloadsPage = @"FEmusic_offline";
static NSString *const kDownloadsReload = @"CONTENT_RELOAD_CONTINUATION_TOKEN_"; // Within the page
static NSString *const kLibraryPages = @"FEmusic_";

static const NSUInteger kMinChips = 3;
static const NSUInteger kMinOtherChips = 2; // One of them only leads back
static const NSUInteger kMaxDepth = 24;
static const NSUInteger kLengthDelimited = 2;

typedef struct {
    uint64_t number;
    uint64_t type;
    NSRange range; // With its number and length
    NSRange value;
} YTMUField;

#pragma mark - Reading

static BOOL readVarint(const uint8_t *bytes, NSUInteger end, NSUInteger *position, uint64_t *value) {
    *value = 0;
    for (NSUInteger shift = 0; shift < 64 && *position < end; shift += 7) {
        uint8_t byte = bytes[(*position)++];
        *value |= (uint64_t)(byte & 0x7f) << shift;
        if (!(byte & 0x80)) return YES;
    }
    return NO;
}

static BOOL readField(const uint8_t *bytes, NSUInteger end, NSUInteger *position, YTMUField *field) {
    NSUInteger start = *position;
    uint64_t tag, length;
    if (!readVarint(bytes, end, position, &tag) || tag >> 3 == 0) return NO;
    field->number = tag >> 3;
    field->type = tag & 7;

    if (field->type == 0) {
        NSUInteger valueStart = *position;
        if (!readVarint(bytes, end, position, &length)) return NO;
        field->value = NSMakeRange(valueStart, *position - valueStart);
    } else {
        if (field->type == 1) length = 8;
        else if (field->type == 5) length = 4;
        else if (field->type != kLengthDelimited || !readVarint(bytes, end, position, &length)) return NO;
        if (length > end - *position) return NO;
        field->value = NSMakeRange(*position, (NSUInteger)length);
        *position += (NSUInteger)length;
    }
    field->range = NSMakeRange(start, *position - start);
    return YES;
}

// YTMUFields. nil if it isn't a message, such as a text.
static NSData *fieldsOfMessage(NSData *message) {
    NSMutableData *fields = [NSMutableData data];
    NSUInteger position = 0;
    while (position < message.length) {
        YTMUField field;
        if (!readField(message.bytes, message.length, &position, &field)) return nil;
        [fields appendBytes:&field length:sizeof(field)];
    }
    return fields.length > 0 ? fields : nil;
}

static BOOL contains(NSData *data, NSString *text) {
    return [data rangeOfData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, data.length)].location != NSNotFound;
}

#pragma mark - Chips

static NSData *valueInChip(NSData *chip, uint64_t number) {
    NSData *data = fieldsOfMessage(chip);
    const YTMUField *fields = data.bytes;
    for (NSUInteger index = 0; index < data.length / sizeof(YTMUField); index++) {
        if (fields[index].number == number && fields[index].type == kLengthDelimited) return [chip subdataWithRange:fields[index].value];
    }
    return nil;
}

static BOOL isChip(NSData *data) {
    if (valueInChip(data, kChipKey).length > 0 && (valueInChip(data, kOnSelected) || valueInChip(data, kOnViewAll))) return YES;
    return contains(data, kLibraryPages);
}

// The indexes of the fields to remove. nil if these fields aren't chips.
static NSIndexSet *downloadsAmongFields(const YTMUField *fields, NSUInteger count, uint64_t number, NSData *message) {
    NSMutableIndexSet *downloads = [NSMutableIndexSet indexSet];
    NSMutableArray<NSData *> *keys = [NSMutableArray array];
    NSUInteger chipCount = 0;
    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].number != number || fields[index].type != kLengthDelimited) continue;
        NSData *chip = [message subdataWithRange:fields[index].value];
        if (!isChip(chip)) return nil;
        chipCount++;
        if (![YTMULibraryChips isDownloads:chip]) continue;
        [downloads addIndex:index];
        NSData *key = valueInChip(chip, kChipKey);
        if (key.length > 0) [keys addObject:key];
    }
    if (chipCount < kMinChips || downloads.count == 0) return nil;

    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].number != number || fields[index].type != kLengthDelimited || [downloads containsIndex:index]) continue;
        NSData *parentKey = valueInChip([message subdataWithRange:fields[index].value], kParentKey);
        if (parentKey && [keys containsObject:parentKey]) [downloads addIndex:index];
    }
    return chipCount - downloads.count >= kMinOtherChips ? downloads : nil;
}

static void appendVarint(NSMutableData *data, uint64_t value) {
    do {
        uint8_t byte = value & 0x7f;
        value >>= 7;
        if (value > 0) byte |= 0x80;
        [data appendBytes:&byte length:1];
    } while (value > 0);
}

// nil if there is nothing to remove
static NSData *messageWithoutDownloads(NSData *message, NSUInteger depth) {
    if (depth > kMaxDepth || ![YTMULibraryChips isDownloads:message]) return nil;
    NSData *data = fieldsOfMessage(message);
    const YTMUField *fields = data.bytes;
    NSUInteger count = data.length / sizeof(YTMUField);

    NSMutableSet<NSNumber *> *numbers = [NSMutableSet set];
    for (NSUInteger index = 0; index < count; index++) {
        NSNumber *number = [NSNumber numberWithUnsignedLongLong:fields[index].number];
        if ([numbers containsObject:number]) continue;
        [numbers addObject:number];

        NSIndexSet *downloads = downloadsAmongFields(fields, count, fields[index].number, message);
        if (!downloads) continue;
        NSMutableData *result = [NSMutableData data];
        for (NSUInteger other = 0; other < count; other++) {
            if (![downloads containsIndex:other]) [result appendData:[message subdataWithRange:fields[other].range]];
        }
        return result;
    }

    // Within one of the messages
    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].type != kLengthDelimited) continue;
        NSData *value = messageWithoutDownloads([message subdataWithRange:fields[index].value], depth + 1);
        if (!value) continue;
        NSMutableData *result = [[message subdataWithRange:NSMakeRange(0, fields[index].range.location)] mutableCopy];
        appendVarint(result, fields[index].number << 3 | kLengthDelimited);
        appendVarint(result, value.length);
        [result appendData:value];
        NSUInteger end = NSMaxRange(fields[index].range);
        [result appendData:[message subdataWithRange:NSMakeRange(end, message.length - end)]];
        return result;
    }
    return nil;
}

@implementation YTMULibraryChips

+ (BOOL)isDownloads:(NSData *)data {
    return contains(data, kDownloadsPage) || contains(data, kDownloadsReload);
}

+ (NSData *)withoutDownloads:(NSData *)data {
    return messageWithoutDownloads(data, 0);
}

@end
