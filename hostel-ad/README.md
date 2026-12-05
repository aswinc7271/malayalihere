# Appu – Hostel ad (Thiruvananthapuram)

Vertical 9:16 (1080×1920, 30 fps, 31 s) ad for two hostels: a Ladies Hostel at Palayam and a Boys Hostel at Vanchiyoor.

**Final video:** `out/hostel-ad.mp4` (loudness normalised to −14 LUFS for social media)

## Scenes
| # | Time | Content |
|---|------|---------|
| 1 | 0–7.4 s | Appu enters and waves; "HOSTEL? തിരുവനന്തപുരത്ത്" |
| 2 | 7.4–15 s | Palayam: Palayam Juma Masjid → University College; LADIES HOSTEL badge, map pin |
| 3 | 15–23 s | Vanchiyoor: District Court → Sree Chithira Thirunal Library; BOYS HOSTEL badge, map pin |
| 4 | 23–31 s | CTA: hostel cards, "ഇപ്പോൾ തന്നെ ബന്ധപ്പെടൂ!", end lines |

Landmark photos are labelled "സമീപത്തെ ലാൻഡ്മാർക്ക്" (nearby landmark). They are never shown as the hostel buildings.

## Add the contact number
No phone number was supplied, so none is shown. To add one, edit `src/config.ts`:
```ts
export const CONTACT_PHONE = "+91 ...";
```
Then re-render:
```bash
npm install
npx remotion render src/index.ts HostelAd out/hostel-ad_raw.mp4 --browser-executable=<path to chrome-headless-shell> --crf=18
ffmpeg -i out/hostel-ad_raw.mp4 -c:v copy -af "loudnorm=I=-14:TP=-1.5:LRA=11" -c:a aac -b:a 192k -movflags +faststart out/hostel-ad.mp4
```

## How it is made
- **Appu**: AI-generated cartoon character (three poses, each with closed-mouth and open-mouth frames). Green screen keyed out and the mouth region aligned with `public/appu_*_{closed,open}.png`.
- **Voice**: Malayalam TTS voice "Abhilash S" (vidIQ). One file per line in `public/raw/vo*.mp3`.
- **Lip sync**: mouth opens and closes from the voice loudness (`src/mouth.json`). It follows the speech rhythm. It is not phoneme-exact.
- **Subtitles**: Malayalam, timed to the pauses in the voice (`src/subs.json`).
- **Music**: AI-generated royalty-free instrumental (`public/music.mp3`). It is ducked to about −10 dB under the voice.
- **Animation/edit**: Remotion (React). Ken Burns on the photos, zoom-through photo transitions, circular scene reveals, spring animations, map-pin drops, whoosh and pop sound effects.

## Photo credits (Wikimedia Commons, CC BY-SA – attribution shown on screen)
See `src/credits.json`.
- Palayam Juma Masjid: Adv.tksujith, CC BY-SA 3.0
- University College Trivandrum 2025: Shyamal L., CC BY-SA 4.0
- District court Vanchiyoor TVM: Sujithshivam511, CC BY-SA 4.0
- Sree Chithira Thirunal Library in Vanchiyoor: Manukrishnan80, CC BY-SA 4.0
