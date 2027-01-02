#import <Foundation/Foundation.h>

// What happened to the sound lately, to find out why it stopped or was distorted. It stays on the device and
// is gone after a launch, but can be copied by holding the text below the slider for the vocals.
void YTMUSoundNote(const char *event, double value); // The event has to be a literal. Can be called while audio plays.
void YTMUSoundTrouble(const char *event, double value); // The same for what was probably heard
BOOL YTMUSoundHadTrouble(void); // In the last minutes
void YTMUSoundNoteLoad(void); // How much of the processor the app needed since the last call
NSString *YTMUSoundLog(void);
