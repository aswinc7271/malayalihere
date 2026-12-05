import React, { useEffect, useState } from "react";
import {
  AbsoluteFill, Sequence, Audio, Img, staticFile, useCurrentFrame, useVideoConfig, spring, interpolate, Easing,
  delayRender, continueRender,
} from "remotion";
import { S1, S2, S3, S4, TOTAL, TRANS, CONTACT_PHONE, CONTACT_LABEL } from "./config";
import {
  Appu, Subtitles, Pin, PhotoCard, LocationTitle, HostelBadge, Bokeh, BuildingIcon, BedIcon, KeyIcon, PhoneIcon,
  ML, EN, clamp, Shot,
} from "./parts";

// Circular reveal used to enter each scene after the first
const Reveal: React.FC<{ cx: number; cy: number; children: React.ReactNode }> = ({ cx, cy, children }) => {
  const f = useCurrentFrame();
  const r = interpolate(f, [0, TRANS], [0, 2300], { ...clamp, easing: Easing.inOut(Easing.cubic) });
  return <AbsoluteFill style={{ clipPath: `circle(${r}px at ${cx}px ${cy}px)` }}>{children}</AbsoluteFill>;
};

// ============ SCENE 1 – Intro ============
const Scene1: React.FC = () => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const vo = S1.vo - S1.from;
  const h1 = spring({ frame: f - (vo + 52), fps, config: { damping: 10, stiffness: 140 } });
  const h2 = spring({ frame: f - (vo + 62), fps, config: { damping: 14, stiffness: 120 } });
  const hi = spring({ frame: f - 4, fps, config: { damping: 12 } });
  const lens = f / fps;
  const rays = f * 0.15;
  return (
    <AbsoluteFill style={{ background: "linear-gradient(170deg, #0B2545 0%, #13557A 45%, #F29E4C 100%)", overflow: "hidden" }}>
      <AbsoluteFill style={{ background: `repeating-conic-gradient(from ${rays}deg at 50% 62%, rgba(255,255,255,0.06) 0deg 8deg, transparent 8deg 20deg)` }} />
      <Bokeh seed={1} color="#FFE0A3" />
      {/* faint city word */}
      <div style={{ position: "absolute", top: 1270, left: -40, right: -40, textAlign: "center", fontFamily: EN, fontWeight: 900, fontSize: 132, color: "rgba(255,255,255,0.07)", letterSpacing: 6, whiteSpace: "nowrap", transform: `translateX(${-f * 0.6 + 60}px)` }}>
        THIRUVANANTHAPURAM
      </div>
      {/* "Hi!" bubble */}
      <div style={{ position: "absolute", left: 640, top: 520, transform: `scale(${hi}) rotate(${(1 - hi) * 20}deg)`, opacity: interpolate(f, [vo + 45, vo + 55], [1, 0], clamp) }}>
        <div style={{ background: "#fff", borderRadius: 40, padding: "14px 34px", fontFamily: ML, fontWeight: 800, fontSize: 64, color: "#13557A", boxShadow: "0 12px 30px rgba(0,0,0,0.3)" }}>ഹായ്!</div>
      </div>
      {/* Headline */}
      <div style={{ position: "absolute", top: 210, left: 0, right: 0, textAlign: "center" }}>
        <div style={{ display: "inline-flex", alignItems: "center", gap: 22, transform: `scale(${h1})`, opacity: Math.min(1, h1 * 2) }}>
          <svg viewBox="0 0 48 48" width={120} height={120} style={{ transform: `rotate(${Math.sin(lens * 3) * 12}deg) translate(${Math.cos(lens * 3) * 6}px, ${Math.sin(lens * 3) * 6}px)` }}>
            <circle cx="20" cy="20" r="13" fill="rgba(255,255,255,0.25)" stroke="#FFD54A" strokeWidth="5" />
            <path d="M30 30l12 12" stroke="#FFD54A" strokeWidth="7" strokeLinecap="round" />
          </svg>
          <div style={{ fontFamily: EN, fontWeight: 900, fontSize: 168, color: "#fff", letterSpacing: 4, textShadow: "0 10px 30px rgba(0,0,0,0.35)" }}>HOSTEL?</div>
        </div>
        <div style={{ marginTop: 6, transform: `translateY(${(1 - h2) * 40}px)`, opacity: h2 }}>
          <span style={{ fontFamily: ML, fontWeight: 800, fontSize: 60, color: "#0B2545", background: "#FFD54A", padding: "6px 30px 12px", borderRadius: 18 }}>തിരുവനന്തപുരത്ത്</span>
        </div>
      </div>
      <Appu pose="wave" vo="vo1" voStart={vo} height={1080} left={540 - 234} bottom={150} enterAt={0} enterFrom="right" />
      <Subtitles vo="vo1" voStart={vo} />
    </AbsoluteFill>
  );
};

// ============ SCENES 2 & 3 – Locations ============
const LocationScene: React.FC<{
  voKey: string; voOffset: number; shots: Shot[]; place: string; placeSize: number; accent: string; gradient: string;
  badgeEn: string; badgeMl: string; icon: "female" | "male"; side: "right" | "left"; bg: string;
}> = ({ voKey, voOffset, shots, place, placeSize, accent, gradient, badgeEn, badgeMl, icon, side, bg }) => {
  const f = useCurrentFrame();
  const appuLeft = side === "right" ? 1080 - 418 + 10 : -10;
  const cur = shots.filter((s) => f >= s.from).slice(-1)[0] ?? shots[0];
  return (
    <AbsoluteFill style={{ background: bg, overflow: "hidden" }}>
      {/* blurred photo backdrop */}
      <AbsoluteFill style={{ opacity: 0.55 }}>
        <Img src={staticFile(`photos/${cur.src}`)} style={{ width: "100%", height: "100%", objectFit: "cover", filter: "blur(38px) saturate(1.2)", transform: "scale(1.2)" }} />
      </AbsoluteFill>
      <AbsoluteFill style={{ background: "linear-gradient(180deg, rgba(5,15,35,0.35) 0%, rgba(5,15,35,0.15) 40%, rgba(5,15,35,0.85) 100%)" }} />
      <PhotoCard shots={shots} enterAt={4} left={50} top={190} width={980} height={980} accent={accent} />
      <div style={{ position: "absolute", left: 70, top: 120 }}>
        <HostelBadge en={badgeEn} ml={badgeMl} at={16} gradient={gradient} icon={icon} />
      </div>
      {/* pin + title */}
      <div style={{ position: "absolute", top: 1200, ...(side === "right" ? { left: 60 } : { right: 60 }), display: "flex", alignItems: "flex-end", gap: 14, flexDirection: side === "right" ? "row" : "row-reverse" }}>
        <Pin at={22} size={96} color={accent} />
        <LocationTitle place={place} at={26} align={side === "right" ? "left" : "right"} accent={accent} size={placeSize} />
      </div>
      <Appu pose="point" vo={voKey} voStart={voOffset} height={760} left={appuLeft} bottom={-80} flip={side === "left"} enterAt={10} enterFrom={side} />
      <Subtitles vo={voKey} voStart={voOffset} bottom={70} />
    </AbsoluteFill>
  );
};

// ============ SCENE 4 – CTA ============
const HostelCard: React.FC<{ en: string; place: string; ml: string; gradient: string; iconColor: string; at: number }> = ({ en, place, ml, gradient, iconColor, at }) => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const s = spring({ frame: f - at, fps, config: { damping: 13, stiffness: 120 } });
  const float = Math.sin((f + at * 3) / 20) * 6;
  return (
    <div style={{ width: 468, padding: "28px 24px 30px", borderRadius: 36, background: gradient, border: "4px solid rgba(255,255,255,0.9)", boxShadow: "0 24px 50px rgba(0,0,0,0.35)", transform: `translateY(${(1 - s) * 140 + float}px) scale(${0.8 + s * 0.2})`, opacity: s, textAlign: "center" }}>
      <div style={{ width: 110, height: 110, margin: "0 auto 14px", borderRadius: 55, background: "#fff", display: "flex", alignItems: "center", justifyContent: "center" }}>
        <BuildingIcon size={70} color={iconColor} />
      </div>
      <div style={{ fontFamily: EN, fontWeight: 900, fontSize: 46, color: "#fff", lineHeight: 1.1 }}>{en}</div>
      <div style={{ margin: "10px auto 0", display: "inline-block", fontFamily: EN, fontWeight: 800, fontSize: 36, color: "#0B2545", background: "#FFD54A", padding: "2px 22px", borderRadius: 14 }}>{place}</div>
      <div style={{ fontFamily: ML, fontWeight: 700, fontSize: 28, color: "rgba(255,255,255,0.95)", marginTop: 10 }}>{ml}</div>
    </div>
  );
};

const Scene4: React.FC = () => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const vo = S4.vo - S4.from + TRANS;
  const head = spring({ frame: f - TRANS + 8, fps, config: { damping: 14 } });
  const cta = spring({ frame: f - (vo + 92), fps, config: { damping: 10, stiffness: 120 } });
  const pulse = 1 + Math.max(0, Math.sin((f - vo) / 6)) * 0.035 * (f > vo + 100 ? 1 : 0);
  const floaters = [
    { C: BedIcon, x: 70, y: 1060, s: 80, d: 0 }, { C: KeyIcon, x: 930, y: 1000, s: 76, d: 20 },
    { C: BuildingIcon, x: 900, y: 1330, s: 70, d: 40 }, { C: KeyIcon, x: 90, y: 1380, s: 60, d: 60 },
  ];
  return (
    <AbsoluteFill style={{ background: "linear-gradient(175deg, #0B2545 0%, #134074 50%, #1D6A96 100%)", overflow: "hidden" }}>
      <Bokeh seed={4} color="#9FD3FF" count={12} />
      <AbsoluteFill style={{ background: `radial-gradient(circle at 50% 72%, rgba(255,213,74,0.35), transparent 45%)` }} />
      {/* header */}
      <div style={{ position: "absolute", top: 110, left: 0, right: 0, display: "flex", justifyContent: "center", alignItems: "flex-end", gap: 12, transform: `translateY(${(1 - head) * -60}px)`, opacity: head }}>
        <Pin at={TRANS - 2} size={70} color="#FF3B3B" />
        <div style={{ fontFamily: EN, fontWeight: 900, fontSize: 66, color: "#fff", letterSpacing: 3, textShadow: "0 6px 20px rgba(0,0,0,0.4)" }}>THIRUVANANTHAPURAM</div>
      </div>
      <div style={{ position: "absolute", top: 270, left: 48, right: 48, display: "flex", justifyContent: "space-between" }}>
        <HostelCard en="LADIES HOSTEL" place="PALAYAM" ml="ലേഡീസ് ഹോസ്റ്റൽ – പാളയം" gradient="linear-gradient(150deg, #FF5E93, #E8407A 60%, #C2185B)" iconColor="#E8407A" at={TRANS - 2} />
        <HostelCard en="BOYS HOSTEL" place="VANCHIYOOR" ml="ബോയ്സ് ഹോസ്റ്റൽ – വഞ്ചിയൂർ" gradient="linear-gradient(150deg, #3FA2FF, #2477E0 60%, #1A4FB8)" iconColor="#2477E0" at={TRANS + 5} />
      </div>
      {floaters.map(({ C, x, y, s, d }, i) => {
        const a = spring({ frame: f - TRANS - 12 - d / 2, fps, config: { damping: 12 } });
        return <div key={i} style={{ position: "absolute", left: x, top: y + Math.sin((f + d) / 18) * 14, opacity: a * 0.85, transform: `scale(${a}) rotate(${Math.sin((f + d) / 25) * 10}deg)` }}>
          <div style={{ width: s + 30, height: s + 30, borderRadius: 24, background: "rgba(255,255,255,0.14)", border: "2px solid rgba(255,255,255,0.3)", display: "flex", alignItems: "center", justifyContent: "center" }}><C size={s} color="#FFD54A" /></div>
        </div>;
      })}
      <Appu pose="thumb" vo="vo4" voStart={vo} height={840} left={540 - 160} bottom={330} enterAt={TRANS - 8} enterFrom="bottom" />
      {/* CTA pill */}
      <div style={{ position: "absolute", left: 0, right: 0, top: 1490, display: "flex", justifyContent: "center", transform: `scale(${cta * pulse})`, opacity: cta }}>
        <div style={{ display: "flex", alignItems: "center", gap: 20, padding: "18px 40px 22px 24px", borderRadius: 80, background: "linear-gradient(90deg, #FFB300, #FFD54A)", boxShadow: "0 18px 40px rgba(0,0,0,0.4)", border: "4px solid #fff" }}>
          <div style={{ width: 78, height: 78, borderRadius: 39, background: "#0B2545", display: "flex", alignItems: "center", justifyContent: "center" }}><PhoneIcon size={46} color="#FFD54A" /></div>
          <div>
            <div style={{ fontFamily: ML, fontWeight: 800, fontSize: 50, color: "#0B2545", lineHeight: 1.3 }}>ഇപ്പോൾ തന്നെ ബന്ധപ്പെടൂ!</div>
            {CONTACT_PHONE && <div style={{ fontFamily: EN, fontWeight: 800, fontSize: 46, color: "#0B2545", lineHeight: 1.1 }}>{CONTACT_LABEL}: {CONTACT_PHONE}</div>}
          </div>
        </div>
      </div>
      <Subtitles vo="vo4" voStart={vo} bottom={70} />
      {/* end card lines (after the voice) */}
      <div style={{ position: "absolute", left: 60, right: 60, bottom: 70, textAlign: "center" }}>
        {["LADIES HOSTEL – PALAYAM", "BOYS HOSTEL – VANCHIYOOR", "THIRUVANANTHAPURAM"].map((t, i) => {
          const s = spring({ frame: f - (vo + 160 + i * 6), fps, config: { damping: 14, stiffness: 140 } });
          return (
            <div key={t} style={{
              fontFamily: EN, fontWeight: i === 2 ? 900 : 800, fontSize: i === 2 ? 50 : 44, letterSpacing: i === 2 ? 5 : 1,
              color: i === 0 ? "#FF8FB5" : i === 1 ? "#8CC8FF" : "#FFD54A", lineHeight: 1.35,
              transform: `translateY(${(1 - s) * 30}px)`, opacity: s, textShadow: "0 4px 14px rgba(0,0,0,0.5)",
            }}>{t}</div>
          );
        })}
      </div>
    </AbsoluteFill>
  );
};

// ============ Main ============
const VOICE = [
  [S1.vo, 196], [S2.vo, 207], [S3.vo, 219], [S4.vo, 147],
];
const musicVolume = (f: number) => {
  let duck = 0;
  for (const [s, d] of VOICE) duck = Math.max(duck, interpolate(f, [s - 8, s, s + d, s + d + 10], [0, 1, 1, 0], clamp));
  const base = 0.26 - duck * 0.18; // ~0.08 under voice
  const fadeIn = interpolate(f, [0, 12], [0, 1], clamp);
  const fadeOut = interpolate(f, [TOTAL - 40, TOTAL - 2], [1, 0], clamp);
  return base * fadeIn * fadeOut;
};

const useFonts = () => {
  const [h] = useState(() => delayRender("fonts"));
  useEffect(() => {
    Promise.all([
      document.fonts.load("700 50px 'Noto Sans Malayalam'", "മലയാളം"),
      document.fonts.load("800 50px 'Noto Sans Malayalam'", "മലയാളം"),
      document.fonts.load("500 50px 'Noto Sans Malayalam'", "മലയാളം"),
      document.fonts.load("900 50px 'Poppins'", "A"),
      document.fonts.load("800 50px 'Poppins'", "A"),
      document.fonts.load("600 50px 'Poppins'", "A"),
    ]).then(() => continueRender(h)).catch(() => continueRender(h));
  }, [h]);
};

export const HostelAd: React.FC = () => {
  useFonts();
  const s2Shots: Shot[] = [
    { src: "palayam_masjid.jpg", label: "Palayam Juma Masjid", from: 0, dur: 108 + TRANS, kb: [1.12, 1.24, 0, 14], origin: "50% 22%" },
    { src: "university_college.jpg", label: "University College, Palayam", from: TRANS + 108, dur: 118, kb: [1.05, 1.18, -18, 0], origin: "40% 55%" },
  ];
  const s3Shots: Shot[] = [
    { src: "vanchiyoor_court.jpg", label: "District Court, Vanchiyoor", from: 0, dur: 118 + TRANS, kb: [1.05, 1.18, 0, 16], origin: "50% 45%" },
    { src: "vanchiyoor_library.jpg", label: "Sree Chithira Thirunal Library, Vanchiyoor", from: TRANS + 118, dur: 122, kb: [1.04, 1.16, 14, 0], origin: "50% 45%" },
  ];
  return (
    <AbsoluteFill style={{ background: "#000" }}>
      <Sequence from={S1.from} durationInFrames={S1.dur + TRANS}><Scene1 /></Sequence>
      <Sequence from={S2.from - TRANS} durationInFrames={S2.dur + TRANS * 2}>
        <Reveal cx={540} cy={700}>
          <LocationScene voKey="vo2" voOffset={S2.vo - S2.from + TRANS} shots={s2Shots} place="PALAYAM" placeSize={96} accent="#E8407A"
            gradient="linear-gradient(90deg, #FF5E93, #C2185B)" badgeEn="LADIES HOSTEL" badgeMl="ലേഡീസ് ഹോസ്റ്റൽ" icon="female" side="right"
            bg="#2A0E22" />
        </Reveal>
      </Sequence>
      <Sequence from={S3.from - TRANS} durationInFrames={S3.dur + TRANS * 2}>
        <Reveal cx={540} cy={700}>
          <LocationScene voKey="vo3" voOffset={S3.vo - S3.from + TRANS} shots={s3Shots} place="VANCHIYOOR" placeSize={84} accent="#2477E0"
            gradient="linear-gradient(90deg, #3FA2FF, #1A4FB8)" badgeEn="BOYS HOSTEL" badgeMl="ബോയ്സ് ഹോസ്റ്റൽ" icon="male" side="left"
            bg="#0A1B33" />
        </Reveal>
      </Sequence>
      <Sequence from={S4.from - TRANS} durationInFrames={S4.dur + TRANS}>
        <Reveal cx={540} cy={1100}><Scene4 /></Reveal>
      </Sequence>

      {/* Audio */}
      <Audio src={staticFile("music.mp3")} volume={musicVolume} />
      <Sequence from={S1.vo}><Audio src={staticFile("raw/vo1.mp3")} /></Sequence>
      <Sequence from={S2.vo}><Audio src={staticFile("raw/vo2.mp3")} /></Sequence>
      <Sequence from={S3.vo}><Audio src={staticFile("raw/vo3.mp3")} /></Sequence>
      <Sequence from={S4.vo}><Audio src={staticFile("raw/vo4.mp3")} /></Sequence>
      {[S2.from - TRANS, S3.from - TRANS, S4.from - TRANS].map((t) => (
        <Sequence key={t} from={t - 4} durationInFrames={20}><Audio src={staticFile("sfx/whoosh.wav")} volume={0.35} /></Sequence>
      ))}
      {[S2.from - TRANS + 26, S3.from - TRANS + 26].map((t) => (
        <Sequence key={t} from={t} durationInFrames={8}><Audio src={staticFile("sfx/pop.wav")} volume={0.25} /></Sequence>
      ))}
    </AbsoluteFill>
  );
};
