#import "YTMUProtobuf.h"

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
        else if (field->type != YTMULengthDelimited || !readVarint(bytes, end, position, &length)) return NO;
        if (length > end - *position) return NO;
        field->value = NSMakeRange(*position, (NSUInteger)length);
        *position += (NSUInteger)length;
    }
    field->range = NSMakeRange(start, *position - start);
    return YES;
}

NSData *YTMUFieldsOfMessage(NSData *message) {
    NSMutableData *fields = [NSMutableData data];
    NSUInteger position = 0;
    while (position < message.length) {
        YTMUField field;
        if (!readField(message.bytes, message.length, &position, &field)) return nil;
        [fields appendBytes:&field length:sizeof(field)];
    }
    return fields.length > 0 ? fields : nil;
}

BOOL YTMUMessageContains(NSData *data, NSString *text) {
    return [data rangeOfData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, data.length)].location != NSNotFound;
}

NSData *YTMUValueInMessage(NSData *message, uint64_t number) {
    NSData *data = YTMUFieldsOfMessage(message);
    const YTMUField *fields = data.bytes;
    for (NSUInteger index = 0; index < data.length / sizeof(YTMUField); index++) {
        if (fields[index].number == number && fields[index].type == YTMULengthDelimited) return [message subdataWithRange:fields[index].value];
    }
    return nil;
}

#pragma mark - Writing

static void appendVarint(NSMutableData *data, uint64_t value) {
    do {
        uint8_t byte = value & 0x7f;
        value >>= 7;
        if (value > 0) byte |= 0x80;
        [data appendBytes:&byte length:1];
    } while (value > 0);
}

void YTMUAppendVarint(NSMutableData *message, uint64_t number, uint64_t value) {
    appendVarint(message, number << 3 | YTMUVarint);
    appendVarint(message, value);
}

void YTMUAppendData(NSMutableData *message, uint64_t number, NSData *value) {
    appendVarint(message, number << 3 | YTMULengthDelimited);
    appendVarint(message, value.length);
    [message appendData:value];
}

NSData *YTMUMessageWithoutFields(NSData *message, NSIndexSet *indexes) {
    NSData *data = YTMUFieldsOfMessage(message);
    const YTMUField *fields = data.bytes;
    NSMutableData *result = [NSMutableData data];
    for (NSUInteger index = 0; index < data.length / sizeof(YTMUField); index++) {
        if (![indexes containsIndex:index]) [result appendData:[message subdataWithRange:fields[index].range]];
    }
    return result;
}

NSData *YTMUMessageReplacing(NSData *message, YTMUField field, NSData *value) {
    NSMutableData *result = [[message subdataWithRange:NSMakeRange(0, field.range.location)] mutableCopy];
    YTMUAppendData(result, field.number, value);
    NSUInteger end = NSMaxRange(field.range);
    [result appendData:[message subdataWithRange:NSMakeRange(end, message.length - end)]];
    return result;
}
