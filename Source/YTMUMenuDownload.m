#import "YTMUMenuDownload.h"
#import "YTMUProtobuf.h"

enum { kListItem = 489973921, kUpsellCommand = 133724106 }; // Within messages that aren't known
enum { kSubtitle = 2, kSubtitleBadge = 15 }; // Of the list item
enum { kVideoID = 4 }; // Of the command's parameters

static NSString *const kIcon = @"/download_";
static const NSUInteger kVideoIDLength = 11;
static const NSUInteger kMaxDepth = 24;

static BOOL hasMessage(NSData *message, uint64_t number, NSUInteger depth) {
    if (depth > kMaxDepth) return NO;
    NSData *data = YTMUFieldsOfMessage(message);
    const YTMUField *fields = data.bytes;
    for (NSUInteger index = 0; index < data.length / sizeof(YTMUField); index++) {
        if (fields[index].type != YTMULengthDelimited) continue;
        if (fields[index].number == number || hasMessage([message subdataWithRange:fields[index].value], number, depth + 1)) return YES;
    }
    return NO;
}

// nil if there is nothing to remove
static NSData *itemWithoutAdvertisement(NSData *item) {
    if (!YTMUMessageContains(item, kIcon) || !hasMessage(item, kUpsellCommand, 0)) return nil;
    NSData *data = YTMUFieldsOfMessage(item);
    const YTMUField *fields = data.bytes;
    NSMutableIndexSet *indexes = [NSMutableIndexSet indexSet];
    for (NSUInteger index = 0; index < data.length / sizeof(YTMUField); index++) {
        if (fields[index].number == kSubtitle || fields[index].number == kSubtitleBadge) [indexes addIndex:index];
    }
    return indexes.count > 0 ? YTMUMessageWithoutFields(item, indexes) : nil;
}

static NSData *rowWithoutAdvertisement(NSData *message, NSUInteger depth) {
    if (depth > kMaxDepth || !YTMUMessageContains(message, kIcon)) return nil;
    NSData *data = YTMUFieldsOfMessage(message);
    const YTMUField *fields = data.bytes;
    for (NSUInteger index = 0; index < data.length / sizeof(YTMUField); index++) {
        if (fields[index].type != YTMULengthDelimited) continue;
        NSData *value = [message subdataWithRange:fields[index].value];
        value = fields[index].number == kListItem ? itemWithoutAdvertisement(value) : rowWithoutAdvertisement(value, depth + 1);
        if (value) return YTMUMessageReplacing(message, fields[index], value);
    }
    return nil;
}

@implementation YTMUMenuDownload

+ (NSData *)ownRow:(NSData *)description {
    return rowWithoutAdvertisement(description, 0);
}

+ (NSData *)messageOfParams:(NSString *)params {
    NSString *base64 = [params stringByRemovingPercentEncoding];
    base64 = [[base64 stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    base64 = [base64 stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"="]];
    if (base64.length == 0) return nil;
    base64 = [base64 stringByPaddingToLength:(base64.length + 3) / 4 * 4 withString:@"=" startingAtIndex:0];
    return [[NSData alloc] initWithBase64EncodedString:base64 options:0];
}

+ (NSString *)videoIDOfParams:(NSString *)params {
    NSData *message = [self messageOfParams:params];
    NSData *value = message ? YTMUValueInMessage(message, kVideoID) : nil;
    if (value.length != kVideoIDLength) return nil;
    NSString *videoID = [[NSString alloc] initWithData:value encoding:NSASCIIStringEncoding];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"] invertedSet];
    return videoID && [videoID rangeOfCharacterFromSet:invalid].location == NSNotFound ? videoID : nil;
}

@end
