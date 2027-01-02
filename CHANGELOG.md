# Changelog

This is a modified version of [YTMusicUltimate](https://github.com/dayanch96/YTMusicUltimate) by Ginsu and Dayanch96.
It is based on version 2.4.1 ([`e5530b1`](https://github.com/dayanch96/YTMusicUltimate/commit/e5530b1), 2026-08-19) and is not affiliated with or supported by its authors.

This file lists what was changed in this fork and when. Like the original, all of it is licensed under the [GNU General Public License v3.0](LICENSE). The changes were made for YouTube Music 9.51.1.

## 2027-01-02

### Added
- A player for the TV. While the screen is mirrored with AirPlay, the TV shows the cover, the controls and large lyrics with furigana and romaji, and follows what is done on the phone: seeking, shuffle, repeat, the vocals and the queue of the offline player. It needs iOS 27 and can be turned off in the player settings. Without a song and in karaoke mode, the TV shows the same as the phone.
- The delay of TVs and wireless speakers, which iOS often doesn't know completely. While the time of the lyrics is adjusted, it can be measured with the microphone or changed by hand. It is saved for each device and used for the lyrics on the phone in all songs.

### Changed
- The chat of a premiere has no button below the title anymore, so that all others fit without scrolling.
- Karaoke mode: a part that is chosen with the lyrics starts four seconds before its first line and goes on for about four seconds after the last one. Lines and notes of the song that are in between aren't shown or judged.

### Fixed
- Casting in a sideloaded app. It lacks an entitlement for multicasts, which the app used to check the permission and to search, so it always asked for access to the local network. The permission is now checked without one, Chromecast and Google TV are searched by the system (Bonjour), and other TVs by asking each address of the Wi-Fi network.
- No sound over AirPlay, and some Bluetooth speakers, with lowering the vocals of online songs turned on. They get the audio early enough now, so changes are heard after a few seconds over AirPlay. While a TV plays the song itself (Cast), the slider tells that the vocals can't be lowered there.
- Noise and interruptions with lowered vocals, most of all right after the slider was moved. The model is prepared before its result is needed, more of the song is ready in advance if that wasn't enough, and the original goes on for a while if the phone is too slow or the result is noise or repeats itself. Moving the slider quickly doesn't click anymore, and peaks aren't cut off over AirPlay. Other TVs aren't searched over the Wi-Fi network while it is used for AirPlay, and less often otherwise. Holding the text below the slider copies a log of what happened to the sound.
- Noise and a lost connection over AirPlay, for example when a song or the volume changes or the app is opened again. Songs are played like those of other music apps now (long-form audio), so that iOS can send them seconds in advance instead of at the last moment. The app also doesn't search for other speakers all the time while it uses AirPlay, new songs are downloaded 20 seconds after they started, and the player for the TV sends fewer pictures and stays there between two songs.
- Interruptions with lowered vocals when a song changes or the app is left. The next song uses the model that is already loaded and no longer takes the time that the current one needs, and two to three more seconds are ready in advance, in the background up to ten. Only while the slider is open it is less, so that changes are heard soon. Calculating the sound also isn't more important than the screen anymore, as long as enough is ready.
- The screen stopped for a moment when Japanese lyrics with furigana or romaji appeared. They are read in the background now. If the screen stops for another reason, the log tells where the app was.
- Ads with the option against them turned on. The app reads them from lists that weren't emptied, whether or not it is told that a song has any.
- Songs that were uploaded as the episode of a podcast have a button for the lyrics too. YouTube Music leaves it out for them.
- Karaoke mode: the video ended too soon after the last line. The music goes on for a few seconds and fades out more slowly, also if the recording was stopped early.
- Karaoke mode: the dots before the first line were missing in the video of a part.
- Karaoke mode: notes that don't exist, and some that were missing. Breaths aren't taken for notes anymore, low notes at the start of a phrase aren't an octave too high, short leftovers at the end of a line belong to the note before them, and a note that was followed by silence isn't dropped because of it.

## 2027-01-01

### Fixed
- The mini player of online songs no longer keeps the title and artist of the last song next to the cover of the one that plays. While a song plays, they are compared with it and corrected, also if the app hasn't loaded the queue of the new song yet.
- 鳳仙花 is read ほうせんか. About 800 more words with three or more kanji are kept together and read as one, like 三日月, 砂時計, 大恋愛 and 沈丁花.
- The romaji no longer divide forms of verbs, like 潜んでる (hisonderu), 死んじゃう, 叫んでも, なりたがってる and 消えてく, and no longer join で to names like 父さん.

## 2026-12-31

### Fixed
- Words like 記念日 that consist of a word and an ending are one word again, with the reading that the ending has there: きねんび and "kinenbi" instead of きねん ひ. This includes about 110 endings, such as 冒険者, 宇宙船 and 最大級, and about 350 words that are read differently, such as 臆病者 (おくびょうもの), 世界中 (せかいじゅう) and 一輪花 (いちりんか).
- About 200 more words have the reading that is usual in songs and not the formal one, such as 朝露 (あさつゆ), 道標 (みちしるべ) and 泡沫 (うたかた).

## 2026-12-30

### Changed
- All texts are translated into Arabic, German, Italian, Japanese, Lithuanian, Polish, Russian, Spanish, Thai, Turkish and Vietnamese. Those of the features of this fork, and some older ones, were only available in English and Chinese. No native speakers have checked them yet, corrections are welcome.
- While karaoke mode prepares a song or changes its key, and while a video is exported, the progress covers the page, so that nothing else on it can be touched. It can be cancelled. It also says that the app has to stay open.
- iOS can't make videos while the app is in the background. If the user leaves it during an export, the video now starts over when they come back instead of failing.
- The name of the singer is now entered at the top of the page where the video is made, in a large field, and no longer while preparing the song. The preview below shows it at once. It is still optional and remembered.
- "Download" in the menus of online songs saves the song like the other downloads of this tweak, without the note about Premium. It asks for a folder and works in the background, so what is playing goes on, and several songs can be chosen one after another. If a song can't be saved that way, it offers to open it in the player instead.
- The notes of the original singer in karaoke mode are much more accurate: hardly any short high notes that nobody sings, long high notes that stay in their octave, one connected melody where several voices sing, and notes that start when they are heard. [GAME](https://github.com/openvpi/GAME), a neural network by Team OpenVPI, finds them on the device. Its model (46 MB, [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)) is downloaded from its authors before the first song with pitch bars. Without it, they are found like before.
- High notes in falsetto, which the network often takes for an octave lower, are now recognized by their overtones and the melody around them.
- The notes leave out quiet single ones of the backing vocals. Lines that only they sing stay.
- Notes are compared with what is really sung: a wide or slow vibrato stays one note at its middle instead of several ones up and down.
- Many singers start each syllable lower and slide into it. That is no longer a note of its own, so several syllables with the same pitch are also shown with the same pitch. Both singing the note at once and sliding into it like the original singer are right. A thin line in front of a note shows where such a slide starts.
- The first notes of a line start where the voice really starts, which is often a bit earlier and lower. Low, quiet syllables there are no longer left out as noise if they have a pitch.
- What only passes a pitch for less than a tenth of a second on the way to another one, and quiet noise without a pitch at the end of a word, is no longer a note.
- Short notes in karaoke mode are judged less strictly, because nobody hits each one of a fast run exactly: they may be up to a tenth of a second late or early, a bit further from the pitch, or in the middle between two of them. If the original singer leaves a note only for a moment, staying at it is right too. Notes of a third of a second or longer are judged like before.
- "Dynamics" in the score of karaoke mode compares the difference between quiet and loud notes with that of the original singer. Before, all of it needed 14 dB, which many of them don't have in their own recordings.
- While singing, the pitch bars are shown a quarter of a second later than the music, so that the voice is already there when the line gets to a note. The lyrics, the recording and the finished video keep their exact times.
- The pitch bars in karaoke mode show how high notes really are. The lines have fixed pitches, with C4, C5 and so on at the left, and all of it moves up or down when the melody does. Before, each page had its own middle, so that high and low parts looked the same.
- When marking the times of lyrics, "Instrumental" is added at the time when it is tapped, also between lines that already have a time. No other time changes. It can also be used while the song is paused.
- The lines on that page can be moved by holding and dragging them, and deleted with a swipe to the left. Several can be selected to delete them or clear their times. All of it can be undone.

### Fixed
- Button titles that are only a little too long, such as "最初から" while singing in Japanese, are no longer cut off. They get smaller edges first, and smaller letters if that isn't enough.
- A syllable that is held at the start of a line, far below or above the next note, is a note of its own again if the network didn't find it. It was only shown as a long slide into the next one.
- A syllable at the start of a line that the original singer whispers, or that goes up from far below, is a line that leads up to the first note. Before, it had no note at all, or one with a pitch that nobody sings. Short and low syllables there that were missing got a note too.
- Shouts between the lines, and words that are shouted and fall a long way, are no longer notes. The voice never stays at a pitch there, so they became a few strange low or high ones.
- Singing that starts more than half an octave below a note is no longer taken for the octave above it, which made the whole note wrong.
- Titles that are too long for their buttons get smaller instead of being cut off, such as "Shuffle" on the page with the offline songs.
- 君 is read きみ in lyrics, unless a name is before it, and 時 is read とき, unless a number is before it. The system often read them くん and じ.
- About 130 more words are read like in songs and not in a formal way, such as 宝物 (たからもの), 夜風 (よかぜ) and 台詞 (せりふ).

## 2026-12-29

### Added
- **Timing of the lyrics**: if they are too early or too late, the clock on the lyrics page moves all of them. A tap on a line means that it is heard now, and − and + move them by a tenth of a second. The cross undoes all of it. It is saved with the lyrics, and also used for the current line in the players, picture in picture, shared videos and karaoke mode.
- **Key of the song in karaoke mode**: up to 6 semitones higher or lower without changing the speed, with a preview. It is remembered for each song, and can also be changed on the page for singing, which starts the recording again. The original vocals and the finished video have the same key. [Rubber Band](https://breakfastquay.com/rubberband/) changes it, so that the original singer still sounds like the same person.
- **Writing lyrics by yourself**: after searching for other lyrics, the menu also has "Edit by myself", even if nothing was found. The lyrics are pasted or corrected with one sentence per line, and then get their times while the song is played, with a tap when each line starts. Any line can be marked again, the last taps can be undone, and instrumental parts can be marked too. Lines that weren't changed keep their times, as do lyrics in the LRC format. Those of online songs aren't deleted with the cache.
- **Pitch bars and score in karaoke mode**: while singing, the notes of the original singer are shown as bars, with your voice as a line over them. Each page has the same number of measures, and it is only empty during interludes. Each syllable has its own bar, also if several of them have the same pitch, and other singers and what is left of the instruments are left out as far as possible. What is right is filled in, vibrato, scoops and turns are marked with signs at their notes, and each phrase is rated with PERFECT, GREAT or GOOD. After the last note the voice is no longer recorded, and a message tells that you can finish before the song ends. The video still has the rest of the music. At the end there is a score with its parts, how often you used vibrato, scoops and turns, the line that you sang best, and a comparison with your best score. If only a part was sung, its times are shown instead, and the score isn't kept as the best one. Only the lines in the chosen part count, not the end of the one before it. Within about half a semitone is right, also an octave higher or lower. Only passing by a note hardly counts. The bars and the score can also be shown in the video, and all of it can be turned off. The notes are found in the original vocals on the device, with the note model of [pYIN](https://github.com/c4dm/pyin) that Tony uses for voices, so that long notes stay whole, while runs of short notes are still separate. The pitch is found by all of its overtones, in the way of SWIPE′ by Arturo Camacho, so that voices with strong effects have notes too. When the same is sung twice an octave apart, the notes near it decide which one is shown, usually the higher one. Echoes and short slides to a note aren't notes. They may be wrong in places, like with harmonies.
- **Singing away from the phone in karaoke mode**: without headphones, the song from the speaker is taken out of the recording by the tweak itself, because iOS also removes a voice that is quiet or sings the same as the original one. The way of iOS can still be chosen for singing close to the phone.
- **Double tap to seek** in the offline player: two quick taps on the left or right of the cover go back or forward by 10 seconds, and each further tap adds as much, like in the online player.

### Changed
- With Liquid Glass, the buttons on the lyrics page are behind a single one that opens them. Any touch next to them closes them, also one that scrolls.
- Lyrics keep their times if the song is up to 30 seconds longer or shorter than the version they were made for, instead of 3. Those that fit are still preferred. Lyrics that are chosen by hand always keep them.
- Shared lyrics and lyrics videos show GitHub's logo and the name of this repository at the bottom instead of those of YouTube Music.
- The links in the settings are separate for this version, with [Threads](https://www.threads.com/@kyabetsu1010) for updates, a [report form in Chinese](https://forms.gle/ijcozFzYge9278S5A) and [GitHub Issues](https://github.com/Chien-JungSu/YTMusicUltimate/issues) for problems, and for the original authors.
- Lyrics that were already shown for an online song are kept when it is downloaded, with the readings and timing that were changed.
- A corrected reading can also be used only for that one word, if the same word is read differently in other lines of the song.
- Karaoke mode leaves out lines that only have signs like ♪.
- The count-in of karaoke mode ends early enough before the first line is really sung, also if that isn't on a beat. In fast songs, only every second beat is counted.

### Fixed
- Readings that left out a syllable, such as 嘆いて (なげいて), also if only the kanji's part was entered by hand, and verbs like 繋いだ in romaji, which is now one word: tsunaida.
- The current line of the lyrics no longer disappears for a moment when the cover in the online player is made larger or smaller.

## 2026-12-28

### Added
- **Karaoke mode** (iOS 16.2 and later): the microphone on the lyrics page opens a page for singing a song, if its lyrics have times. It works for songs that are downloaded and for those that are played online, and everything is done on the device.
  - The part is chosen on a picture of the song, in steps of a tenth of a second, or by its first and last line. The lyrics can be moved if they don't fit the music, also by tapping when a word is heard.
  - A metronome counts 4 or 8 beats before the recording starts. Its tempo is found in the song, and can be changed by hand or by tapping along.
  - While singing, a slider changes how loud the original vocals are, which only the user hears. After a pause, a tap on a line goes on from there and replaces what was recorded after it.
  - With Bluetooth headphones, the microphone of the iPhone is used and the delay is corrected. With wired ones, the user can hear themselves. Without headphones, iOS removes the song from the recording.
  - Afterwards the voice is mixed with the song without its vocals, with sliders for both, the reverb and the timing. The video has two designs, each in portrait and landscape, where the lyrics change their color while they are sung. It can be saved to Photos or shared.
- **Share lyrics as a video**: a swipe on the page for sharing lyrics turns the picture into a video of 30 seconds of the song. The current line is at the top with a marker drawn over it, and the next ones move up when they are sung. It starts with the first chosen line, and dragging the lyrics or tapping a line chooses another start. It can be saved to Photos or shared like the picture, in the same colors, and is only there for lyrics with times. For songs that aren't downloaded, only this part is loaded. What was playing is paused meanwhile and goes on afterwards.

### Changed
- **Always portrait** on the iPhone, also without the rotation lock, because the app has no design for landscape. Only a video that is put in full screen with its button or a gesture still turns.
- Both mini players show the progress of the song in the same way: with Liquid Glass, the glass itself is brighter up to the current time and darker after it. Without, it is a line at the bottom.
- The offline player shows the name of the song's folder at the top, which is the playlist it was downloaded with.
- The option to hide the Library/Downloads button also removes Downloads from the account page.

### Fixed
- Online songs could get stuck after dragging the progress bar while they played, if lowering the vocals of online songs was turned on.
- After dragging the progress bar of a downloaded song, a bit of the old position was still heard.
- With SponsorBlock, going back to the start of a song no longer skips its intro again.

## 2026-12-27

### Added
- **Lower the vocals** (iOS 16.2 and later): the microphone in the offline player opens a slider for how loud the vocals of downloaded songs are. It uses the model that Apple Music has for this in iOS, on the device, and is off after each launch. A tap next to the slider closes it.
- **Lower the vocals of online songs** (experimental, off by default): the same slider in the app's player, where changes are heard after about half a second. It can be turned on in the player options and needs a restart, because all online songs are then played in another way.
- **Current line of the lyrics** in the app's own player, above the title. It has the same option as in the offline player, which is now also in the player options, and shows furigana and romaji for Japanese songs if they are turned on.
- **The lyrics page of the app** shows the same lyrics as the offline player: furigana and romaji for Japanese songs, a search for other lyrics, and lyrics from lrclib.net for songs and covers that have none on YouTube Music. The button for it always works.
- **Share lyrics** as a picture, from the lyrics of both players: the share button, or holding a line, starts choosing up to 8 lines that follow each other. The picture, which can also be saved to Photos, has the cover and title, a color of choice, and furigana and romaji if they are shown. Holding a Japanese line with kanji still corrects its readings.
- **Continue online songs**: after a launch, the last song goes on where it was stopped. The app only did this for podcasts.
- **Large cover** in the offline player: a tap on the cover extends it to the top of the screen, like in the app's player. Another tap makes it a square again.
- **Discord activity**: shows the song that plays, online or downloaded, with its cover and progress on your Discord profile. Off by default, and only in builds with the Discord Social SDK (see the [README](README.md#discord-activity-optional)). The SDK is not part of this repository.

### Changed
- The buttons below the title in the app's player are always in the same order: like, dislike, lyrics, save, download, share. All are circles of the same size with only an icon, so that they fit without scrolling, and there are none for comments and for the mix of the song.
- The cover of the offline player moves with the finger when swiping to another song, like in the mini player.
- Messages at the bottom are as wide as the floating tab bar.
- The small text on the page for playlist downloads is brighter, on a darker background.

### Fixed
- The option to hide the Library/Downloads button also removes the Downloads chip of the library, and the library no longer opens with the downloads.
- Kanji that are written with look-alike radical symbols in some lyrics (⽌ instead of 止) now have readings.
- Romaji keeps the double consonant of a small っ that is followed by a quotation mark: 「ぎゅっ」て is "gyut" te.
- No more error message although the lyrics are shown in Picture in Picture.
- The app could freeze and be closed by iOS if its window changed while a menu was open.
- The icons of the floating tab bar no longer stay dark behind its glass after the app was in the background.

## 2026-12-26

### Added
- **Liquid Glass** (iOS 26 and later): messages, dialogs, hints, menus, sheets, search fields, switches and the progress box of the app, both mini players and a floating tab bar.
- **Offline mode**: can be turned on in the downloads and uses no data. Without a connection, the other tabs are disabled.
- **Search field** at the top of the online playlists.
- **Current line of the lyrics** in the offline player and in Picture in Picture. Both are off by default.
- Swipes in the offline player to change the song, close the player and open the queue.
- Covers in the queue and the total duration of folders.
- The offline player remembers the last song and position. When the connection is lost, the current song continues from its downloaded file if there is one.
- A tap on the open downloads tab scrolls to the top.

### Changed
- The offline player is arranged like the app's own player, and both mini players have the same size.
- Swipe a downloaded song to the right to share or rename it, and to the left to delete or move it.
- The other actions for downloads are in a "⋯" menu, and the search for other lyrics is next to the あ and Aa buttons.
- Furigana and romaji are used wherever lyrics are shown.

### Fixed
- The option to hide the Library/Downloads button removes it completely.
- Crashes after turning on offline mode and while opening Picture in Picture.
- Readings with long vowels, such as 大きな (おおきな), and words that belong together in romaji, such as dakara and dakedo.

## 2026-12-25

### Added
- **Playlist downloads** with the playlist's own download button or by link. They continue in the background and show their progress on a full page, and in a Live Activity.
- **Automatic downloads** of songs while they are played, and a switch for downloads over mobile data.
- **Offline player** with a queue, shuffle, repeat and a mini player.
- **Folders** for downloaded songs with their own covers, a search, and the size of songs and folders.
- **Offline lyrics**: from YouTube Music if it has them, otherwise from [LRCLIB](https://lrclib.net). Also finds songs with romanized or translated titles and covers.
- **Furigana and romaji** for Japanese lyrics. Hold a line to correct a reading.
- The build can use an Intel machine.

### Fixed
- Crashes after a download and in SponsorBlock on YouTube Music 9.51.

## 2026-12-24

### Fixed
- Crash when downloading on YouTube Music 9.23 and later, by [aminsaedi](https://github.com/aminsaedi) ([#466](https://github.com/dayanch96/YTMusicUltimate/pull/466) of the original).
