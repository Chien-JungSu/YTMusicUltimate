#import <Foundation/Foundation.h>

// Reading and changing protocol buffers whose messages aren't known

enum { YTMUVarint = 0, YTMULengthDelimited = 2 };

typedef struct {
    uint64_t number;
    uint64_t type;
    NSRange range; // With its number and length
    NSRange value;
} YTMUField;

NSData *YTMUFieldsOfMessage(NSData *message); // YTMUFields. nil if it isn't a message, such as a text.
BOOL YTMUMessageContains(NSData *message, NSString *text);
NSData *YTMUValueInMessage(NSData *message, uint64_t number); // The first length delimited one, nil if there is none

void YTMUAppendVarint(NSMutableData *message, uint64_t number, uint64_t value);
void YTMUAppendData(NSMutableData *message, uint64_t number, NSData *value);
NSData *YTMUMessageWithoutFields(NSData *message, NSIndexSet *indexes);
NSData *YTMUMessageReplacing(NSData *message, YTMUField field, NSData *value); // Of one of its length delimited fields
