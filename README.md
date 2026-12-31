# YTMusicUltimate
<p align="center">
<img src=https://user-images.githubusercontent.com/38832025/235781424-06d81647-b3db-4d9b-94dc-cd65cdf09145.png?raw=true) />
</p>    

<p align="center">
<img src=https://user-images.githubusercontent.com/38832025/235781207-6d1ad44e-0c32-4aec-9c75-cb928ca8a0d3.png?raw=true) />
</p>

<p align="center">
The best tweak for the YouTube Music on iOS.
</p>

> [!NOTE]
> This is a modified version of [YTMusicUltimate](https://github.com/dayanch96/YTMusicUltimate) by Ginsu and Dayanch96, changed since December 2026. See the **[changelog](CHANGELOG.md)** for what is different. It is licensed under the [GPL-3.0](LICENSE), like the original. The key of songs is changed by the [Rubber Band Library](https://breakfastquay.com/rubberband/) (GPL-2.0 or later), whose source is [included](Source/Utils/RubberBand). The notes for the score in karaoke mode are found with [GAME](https://github.com/openvpi/GAME) by Team OpenVPI, whose [structure](Source/YTMUKTVModel.m) is reimplemented here (its code has the MIT license). Its model isn't part of this repository or its builds: the app downloads the unchanged file from the authors when it is first needed, and it is licensed under [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/), so only for non-commercial use. Without it, they are found with the [model](Source/YTMUKTVNotes.m) of [pYIN](https://github.com/c4dm/pyin) by Matthias Mauch and Queen Mary, University of London (GPL-2.0 or later).
>
> **Problems or ideas?** Fill in the **[report form (in Chinese)](https://forms.gle/ijcozFzYge9278S5A)** or open an [issue](https://github.com/Chien-JungSu/YTMusicUltimate/issues), but please don't ask the original authors about this version.
>
> **回報問題或建議新功能：** 請填寫 **[中文回報表單](https://forms.gle/ijcozFzYge9278S5A)**，不需要 GitHub 帳號。

## Download Links

* **Jailbreak:**
Add __[https://ginsu.dev/repo](https://ginsu.dev/repo)__ to your favorite installer and download latest version from there, or from __[Releases](https://github.com/ginsudev/YTMusicUltimate/releases)__ page.

(arm.deb version for Rootful and arm64.deb version for Rootless devices)

* **Sideloading:**
  We no longer provide a sideloading IPA but you can build one yourself, keep reading:

## How to build a YTMusicUltimate IPA by yourself using Github actions

If this is your first time here, start from step 1. If you built a YTMU IPA before, skip steps 1 and 2. Instead, click on the "Sync fork" button to get the latest version of the tweak and continue through step 3.

1. Fork this repository using the fork button on the top right.
2. On your forked repository, go to Repository Settings > Actions, enable Read and Write permissions.
3. Go to the Actions tab on your forked repo, click on "Build and Release YTMusicUltimate" located on the left side. Click "Run workflow" button located on the right side.
4. Find a decrypted YTMusic .ipa file (we cannot provide you this due to legal reasons) and upload it to a file provider(filebin.net or Dropbox is recommended). Paste the url to the necessary field and click "Run workflow".
5. Wait for the build to finish. You can download the tweaked IPA from the releases section of your forked repo. (If you can't find the releases section, go to your forked repo and add /releases to the url. i.e github.com/user/YTMusicUltimate/releases)

### Discord activity (optional)

The song that plays can be shown on your Discord profile. This needs the Discord Social SDK, which is not part of this repository:

1. Create an application in the [Discord Developer Portal](https://discord.com/developers/applications), open "Discord Social SDK" in it and get the download link of the SDK for C++.
2. Paste this link into the field for the Discord Social SDK when you run the workflow.
3. In the app, open the settings of YTMusicUltimate > Discord and log in.

Without the link, the IPA is built without this feature. It uses the Discord application of this fork. For your own one, turn on "Public Client" and add the redirect `discord-APPLICATION_ID:/authorize/callback` on its OAuth2 page, and change `kApplicationID` in `Source/YTMUDiscord.m`. Discord's terms apply to the SDK, so check them before you share an IPA that contains it.

## IPA building troubleshooting(I can't build the IPA/Github action fails/I can't find the releases section etc.)

99.9% of the time, the culprit is the IPA URL you provided. You HAVE TO provide a decryped IPA. It cannot be any other extension, it has to be a **.ipa** file. Find a decrypted YTMusic IPA(we can't help you with that), upload it to filebin.net or Dropbox, give the direct link to the GitHub action. If you find a working ipa and upload it properly, everything will start working perfectly, pinky promise.

If the github action works and you cannot find where you can download the result, you need to add /releases to the url of your forked repository. It'll probably look like this: https://github.com/YOURUSERNAME/YTMusicUltimate/releases, don't forget to replace the YOURUSERNAME part with your username. It may seem invisible but if the github action is successful, IPA will be there.


## How to build the package by yourself on your device
1. Install __[Theos](https://theos.dev/docs/installation)__
2. Clone this repo __[using git](https://docs.github.com/en/repositories/creating-and-managing-repositories/cloning-a-repository)__
3. Cd your YTMusicUltimate folder and run:

   • '**make clean package**' to build deb for rootful device
   
   • '**make clean package ROOTLESS=1**' to build deb for rootless device
   
   • '**make clean package SIDELOADING=1**' to build deb for injecting in to ipa
   
   

   • To learn how to inject tweaks in to ipa visit __[here (Azule)](https://github.com/Al4ise/Azule)__




Made with ❤ by Ginsu and Dayanch96
