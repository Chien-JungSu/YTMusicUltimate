#import "YTMULibraryChips.h"
#import "YTMUProtobuf.h"

// The description is a protocol buffer whose outer messages aren't known. So this looks for the list
// of chips in all of them. A chip is a ChipBarFilterOptions, it has these fields:
enum { kOnSelected = 2, kOnViewAll = 3, kChipKey = 7, kParentKey = 8 };

static NSString *const kDownloadsPage = @"FEmusic_offline";
static NSString *const kDownloadsReload = @"CONTENT_RELOAD_CONTINUATION_TOKEN_"; // Within the page
static NSString *const kLibraryPages = @"FEmusic_";

static const NSUInteger kMinChips = 3;
static const NSUInteger kMinOtherChips = 2; // One of them only leads back
static const NSUInteger kMaxDepth = 24;

#pragma mark - Chips

static BOOL isChip(NSData *data) {
    if (YTMUValueInMessage(data, kChipKey).length > 0 && (YTMUValueInMessage(data, kOnSelected) || YTMUValueInMessage(data, kOnViewAll))) return YES;
    return YTMUMessageContains(data, kLibraryPages);
}

// The indexes of the fields to remove. nil if these fields aren't chips.
static NSIndexSet *downloadsAmongFields(const YTMUField *fields, NSUInteger count, uint64_t number, NSData *message) {
    NSMutableIndexSet *downloads = [NSMutableIndexSet indexSet];
    NSMutableArray<NSData *> *keys = [NSMutableArray array];
    NSUInteger chipCount = 0;
    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].number != number || fields[index].type != YTMULengthDelimited) continue;
        NSData *chip = [message subdataWithRange:fields[index].value];
        if (!isChip(chip)) return nil;
        chipCount++;
        if (![YTMULibraryChips isDownloads:chip]) continue;
        [downloads addIndex:index];
        NSData *key = YTMUValueInMessage(chip, kChipKey);
        if (key.length > 0) [keys addObject:key];
    }
    if (chipCount < kMinChips || downloads.count == 0) return nil;

    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].number != number || fields[index].type != YTMULengthDelimited || [downloads containsIndex:index]) continue;
        NSData *parentKey = YTMUValueInMessage([message subdataWithRange:fields[index].value], kParentKey);
        if (parentKey && [keys containsObject:parentKey]) [downloads addIndex:index];
    }
    return chipCount - downloads.count >= kMinOtherChips ? downloads : nil;
}

// nil if there is nothing to remove
static NSData *messageWithoutDownloads(NSData *message, NSUInteger depth) {
    if (depth > kMaxDepth || ![YTMULibraryChips isDownloads:message]) return nil;
    NSData *data = YTMUFieldsOfMessage(message);
    const YTMUField *fields = data.bytes;
    NSUInteger count = data.length / sizeof(YTMUField);

    NSMutableSet<NSNumber *> *numbers = [NSMutableSet set];
    for (NSUInteger index = 0; index < count; index++) {
        NSNumber *number = [NSNumber numberWithUnsignedLongLong:fields[index].number];
        if ([numbers containsObject:number]) continue;
        [numbers addObject:number];

        NSIndexSet *downloads = downloadsAmongFields(fields, count, fields[index].number, message);
        if (!downloads) continue;
        return YTMUMessageWithoutFields(message, downloads);
    }

    // Within one of the messages
    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].type != YTMULengthDelimited) continue;
        NSData *value = messageWithoutDownloads([message subdataWithRange:fields[index].value], depth + 1);
        if (value) return YTMUMessageReplacing(message, fields[index], value);
    }
    return nil;
}

@implementation YTMULibraryChips

+ (BOOL)isDownloads:(NSData *)data {
    return YTMUMessageContains(data, kDownloadsPage) || YTMUMessageContains(data, kDownloadsReload);
}

+ (NSData *)withoutDownloads:(NSData *)data {
    return messageWithoutDownloads(data, 0);
}

@end
