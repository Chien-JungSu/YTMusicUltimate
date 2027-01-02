#import <Foundation/Foundation.h>

// Finds out where the app was when its screen didn't react for a moment, for the log in YTMUSoundLog. Only while
// the app is open, and nothing else than addresses of code is kept.
NSArray<NSString *> *YTMUFreezes(void); // A line for each of the last ones
