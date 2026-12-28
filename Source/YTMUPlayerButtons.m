#import "YTMUPlayerButtons.h"
#import "YTMUProtobuf.h"

// Buttons are found by their icons
static NSString *const kAnyIcon = @"_24pt";
static NSString *const kCommentsIcon = @"/text_bubble_24pt";
static NSString *const kMixIcon = @"/mix_24pt";
static NSString *const kLyricsIcon = @"/quote_24pt";
static NSString *const kSaveIcon = @"/playlist_add";
static NSString *const kShareIcon = @"/share_24pt";
static NSString *const kLyricsPanel = @"PAmusic_watch_lyrics_panel";

static const NSUInteger kMinButtons = 3;
static const NSUInteger kMaxDepth = 24;

// Kinds of buttons
static const uint64_t kContent = 10; // Has one of these
static const uint64_t kButton = 461054335;
static const uint64_t kLikeButtons = 484586709; // Contains two buttons
static const uint64_t kDownloadButton = 1218;
static const uint64_t kLikeCount = 7; // Of kLikeButtons, where the current number is found. It replaces the title.
static const uint64_t kDownloadTitles = 15; // Of kDownloadButton

// Of a button
enum { kIcon = 2, kTitle = 3, kOnTap = 4, kState = 14, kOnDisabledTap = 38 };
static const uint64_t kIsActive = 1;

// A tap that opens the panel, as the server sends it for songs with lyrics
static const uint64_t kCommand = 169495254;
static const uint64_t kShowPanel = 138681778;
static const uint64_t kPanel = 138681066;
static const uint64_t kPanelHeader = 138681548;
static NSString *const kPanelBackground = @"EjtZVE1fV0FUQ0hfUEFHRV9FTkdBR0VNRU5UX1BBTkVMX0JBQ0tHUk9VTkRfQ09MT1JfRU5USVRZX0tFWSD9AygB";
static NSString *const kNoLyrics = @"igsRCg90XzVGZ3dIcmpnbGkxLTE%3D"; // The content for a song without lyrics, which is covered

static NSData *textData(NSString *text) {
    return [text dataUsingEncoding:NSUTF8StringEncoding];
}

static NSData *message(uint64_t number, NSData *value) {
    NSMutableData *data = [NSMutableData data];
    YTMUAppendData(data, number, value);
    return data;
}

static NSData *panelIdentifier(void) {
    NSMutableData *identifier = [NSMutableData data];
    YTMUAppendVarint(identifier, 1, 1); // Of the player
    YTMUAppendData(identifier, 3, textData(kLyricsPanel));
    return identifier;
}

static NSData *openLyrics(NSData *title) {
    NSMutableData *panel = [NSMutableData data];
    NSData *header = message(1, message(4, title));
    YTMUAppendData(panel, 2, message(kPanelHeader, header));
    YTMUAppendVarint(panel, 5, 95102);
    YTMUAppendVarint(panel, 6, 1);
    YTMUAppendData(panel, 18, panelIdentifier());
    YTMUAppendVarint(panel, 20, 1);
    YTMUAppendVarint(panel, 37, 4);
    YTMUAppendData(panel, 41, textData(kPanelBackground));

    NSMutableData *configuration = [NSMutableData data];
    YTMUAppendData(configuration, 1, message(kPanel, panel));
    YTMUAppendData(configuration, 3, textData(kNoLyrics));

    NSMutableData *show = [NSMutableData data];
    YTMUAppendData(show, 10, panelIdentifier());
    YTMUAppendData(show, 11, configuration);
    return message(kCommand, message(kShowPanel, show));
}

// Of songs without lyrics. The button is within other messages.
static NSData *enabledLyrics(NSData *data, NSUInteger depth) {
    NSData *fieldData = depth > 0 ? YTMUFieldsOfMessage(data) : nil;
    const YTMUField *fields = fieldData.bytes;
    NSUInteger count = fieldData.length / sizeof(YTMUField);

    NSData *title = YTMUValueInMessage(data, kTitle);
    if (YTMUValueInMessage(data, kOnDisabledTap) && title && !YTMUValueInMessage(data, kOnTap)) {
        NSMutableIndexSet *removed = [NSMutableIndexSet indexSet];
        for (NSUInteger index = 0; index < count; index++) {
            if (fields[index].number == kState || fields[index].number == kOnDisabledTap) [removed addIndex:index];
        }
        NSMutableData *button = [YTMUMessageWithoutFields(data, removed) mutableCopy];
        YTMUAppendVarint(button, kState, kIsActive);
        YTMUAppendData(button, kOnTap, openLyrics(title));
        return button;
    }

    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].type != YTMULengthDelimited) continue;
        NSData *value = [data subdataWithRange:fields[index].value];
        if (!YTMUMessageContains(value, kLyricsIcon)) continue;
        value = enabledLyrics(value, depth - 1);
        if (value) return YTMUMessageReplacing(data, fields[index], value);
    }
    return nil;
}

// The number is the one of the message. The texts for VoiceOver are others and stay.
static NSData *withoutTitle(NSData *data, uint64_t number, NSUInteger depth) {
    uint64_t title = number == kButton ? kTitle : number == kDownloadButton ? kDownloadTitles : number == kLikeButtons ? kLikeCount : 0;
    NSData *fieldData = depth > 0 ? YTMUFieldsOfMessage(data) : nil;
    if (!fieldData) return data;
    const YTMUField *fields = fieldData.bytes;
    NSUInteger count = fieldData.length / sizeof(YTMUField);

    NSMutableData *result = [NSMutableData data];
    for (NSUInteger index = 0; index < count; index++) {
        if (title != 0 && fields[index].number == title) continue;
        NSData *value = [data subdataWithRange:fields[index].value];
        // Only like buttons contain others
        BOOL hasButton = number != kButton && number != kDownloadButton && fields[index].type == YTMULengthDelimited;
        if (hasButton && (number == 0 || number == kContent || YTMUMessageContains(value, kAnyIcon))) {
            YTMUAppendData(result, fields[index].number, withoutTitle(value, fields[index].number, depth - 1));
        } else {
            [result appendData:[data subdataWithRange:fields[index].range]];
        }
    }
    return result;
}

// From the left
static NSUInteger placeOfButton(NSData *data) {
    NSData *content = YTMUValueInMessage(data, kContent);
    if (YTMUValueInMessage(content, kLikeButtons)) return 0;
    if (YTMUValueInMessage(content, kDownloadButton)) return 3;
    NSData *icon = YTMUValueInMessage(YTMUValueInMessage(content, kButton), kIcon);
    if (YTMUMessageContains(icon, kLyricsIcon)) return 1;
    if (YTMUMessageContains(icon, kSaveIcon)) return 2;
    if (YTMUMessageContains(icon, kShareIcon)) return 4;
    return 5; // Only for few songs, such as the chat of a premiere
}

// nil if these fields aren't the buttons
static NSArray<NSData *> *buttonsAmongFields(const YTMUField *fields, NSUInteger count, uint64_t number, NSData *data) {
    NSMutableArray<NSData *> *buttons = [NSMutableArray array];
    NSUInteger iconCount = 0;
    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].number != number || fields[index].type != YTMULengthDelimited) continue;
        NSData *button = [data subdataWithRange:fields[index].value];
        [buttons addObject:button];
        if (YTMUMessageContains(button, kAnyIcon)) iconCount++;
    }
    return buttons.count >= kMinButtons && iconCount >= kMinButtons ? buttons : nil;
}

static NSData *changedMessage(NSData *data, NSUInteger depth) {
    if (depth > kMaxDepth || !YTMUMessageContains(data, kAnyIcon)) return nil;
    NSData *fieldData = YTMUFieldsOfMessage(data);
    const YTMUField *fields = fieldData.bytes;
    NSUInteger count = fieldData.length / sizeof(YTMUField);

    NSMutableSet<NSNumber *> *numbers = [NSMutableSet set];
    for (NSUInteger index = 0; index < count; index++) {
        uint64_t number = fields[index].number;
        if ([numbers containsObject:@(number)]) continue;
        [numbers addObject:@(number)];
        NSArray<NSData *> *buttons = buttonsAmongFields(fields, count, number, data);
        if (!buttons) continue;

        NSMutableArray<NSMutableArray<NSData *> *> *places = [NSMutableArray array];
        for (NSData *button in buttons) {
            if (YTMUMessageContains(button, kCommentsIcon) || YTMUMessageContains(button, kMixIcon)) continue;
            NSData *enabled = YTMUMessageContains(button, kLyricsIcon) ? enabledLyrics(button, 4) : nil;
            NSUInteger place = placeOfButton(button);
            while (places.count <= place) [places addObject:[NSMutableArray array]];
            [places[place] addObject:withoutTitle(enabled ?: button, 0, kMaxDepth)];
        }

        BOOL isAdded = NO;
        NSMutableData *result = [NSMutableData data];
        for (NSUInteger other = 0; other < count; other++) {
            if (fields[other].number != number || fields[other].type != YTMULengthDelimited) {
                [result appendData:[data subdataWithRange:fields[other].range]];
                continue;
            }
            if (isAdded) continue;
            isAdded = YES;
            for (NSArray<NSData *> *place in places) {
                for (NSData *button in place) YTMUAppendData(result, number, button);
            }
        }
        return [result isEqualToData:data] ? nil : result;
    }

    // Within one of the messages
    for (NSUInteger index = 0; index < count; index++) {
        if (fields[index].type != YTMULengthDelimited) continue;
        NSData *value = changedMessage([data subdataWithRange:fields[index].value], depth + 1);
        if (value) return YTMUMessageReplacing(data, fields[index], value);
    }
    return nil;
}

@implementation YTMUPlayerButtons

+ (NSData *)changedDescription:(NSData *)data {
    return changedMessage(data, 0);
}

@end
