import React from "react";
import { Img, staticFile, useCurrentFrame, useVideoConfig, spring, interpolate, Easing } from "remotion";
import mouth from "./mouth.json";
import subs from "./subs.json";
import credits from "./credits.json";

export const ML = "'Noto Sans Malayalam', sans-serif";
export const EN = "'Poppins', sans-serif";
export const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

// ---------------- Appu (2-frame lip-sync driven by the voice track) ----------------
const POSES = {
  wave: { w: 486, h: 1122 },
  point: { w: 613, h: 1123 },
  thumb: { w: 430, h: 1127 },
};
type Pose = keyof typeof POSES;

export const Appu: React.FC<{
  pose: Pose; vo: string; voStart: number; height: number; left: number; bottom: number;
  flip?: boolean; enterAt?: number; enterFrom?: "left" | "right" | "bottom";
}> = ({ pose, vo, voStart, height, left, bottom, flip = false, enterAt = 0, enterFrom = "right" }) => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const arr: number[] = (mouth as any)[vo].open;
  const i = f - voStart;
  const open = i >= 0 && i < arr.length && arr[i] === 1;
  const p = POSES[pose];
  const width = (p.w / p.h) * height;
  const enter = spring({ frame: f - enterAt, fps, config: { damping: 13, stiffness: 110, mass: 0.9 } });
  const dx = enterFrom === "bottom" ? 0 : (1 - enter) * (enterFrom === "right" ? 900 : -900);
  const dy = enterFrom === "bottom" ? (1 - enter) * 1400 : 0;
  const t = f / fps;
  const bob = Math.sin(t * 2 * Math.PI * 0.9) * 7;
  const talk = open ? -5 : 0; // tiny lift while talking for liveliness
  const breathe = 1 + Math.sin(t * 2 * Math.PI * 0.5) * 0.008;
  const tilt = Math.sin(t * 2 * Math.PI * 0.33) * 1.1;
  const landSquash = interpolate(enter, [0.85, 1], [0.97, 1], clamp);
  return (
    <div style={{ position: "absolute", left, bottom, width, height }}>
      {/* ground shadow */}
      <div style={{
        position: "absolute", left: width * 0.12, bottom: -18, width: width * 0.76, height: 46,
        borderRadius: "50%", background: "radial-gradient(ellipse at center, rgba(0,0,0,0.45), rgba(0,0,0,0) 70%)",
        transform: `translateX(${dx}px) scaleX(${1 - bob / 120})`, opacity: enter,
      }} />
      <div style={{
        position: "absolute", inset: 0,
        transform: `translate(${dx}px, ${dy + bob + talk}px) rotate(${tilt}deg) scale(${(flip ? -1 : 1) * breathe}, ${breathe * landSquash})`,
        transformOrigin: "50% 100%",
        filter: "drop-shadow(0 18px 30px rgba(0,0,0,0.35))",
      }}>
        <Img src={staticFile(`appu_${pose}_closed.png`)} style={{ position: "absolute", width: "100%", height: "100%" }} />
        <Img src={staticFile(`appu_${pose}_open.png`)} style={{ position: "absolute", width: "100%", height: "100%", opacity: open ? 1 : 0 }} />
      </div>
    </div>
  );
};

// ---------------- Subtitles ----------------
const HL = ["അപ്പു", "തിരുവനന്തപുരത്ത്", "പാളയത്ത്", "ലേഡീസ്", "ഹോസ്റ്റലുണ്ട്", "വഞ്ചിയൂരിൽ", "ബോയ്സ്", "ഹോസ്റ്റലുമുണ്ട്", "ബന്ധപ്പെടൂ!", "ബന്ധപ്പെടാം.", "ചെയ്യാം."];
export const Subtitles: React.FC<{ vo: string; voStart: number; bottom?: number }> = ({ vo, voStart, bottom = 96 }) => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const list: { text: string; start: number; end: number }[] = (subs as any)[vo];
  const t = (f - voStart) / fps;
  const idx = list.findIndex((c, k) => t >= c.start - 0.08 && t < (k === list.length - 1 ? c.end + 0.45 : list[k + 1].start - 0.08));
  if (idx < 0) return null;
  const c = list[idx];
  const local = Math.round((t - (c.start - 0.08)) * fps);
  const pop = spring({ frame: local, fps, config: { damping: 14, stiffness: 180 } });
  return (
    <div style={{ position: "absolute", left: 44, right: 44, bottom, display: "flex", justifyContent: "center" }}>
      <div style={{
        maxWidth: 1000, padding: "20px 34px 24px", borderRadius: 30,
        background: "rgba(8,18,38,0.78)", border: "2px solid rgba(255,255,255,0.14)",
        boxShadow: "0 12px 40px rgba(0,0,0,0.35)", backdropFilter: "blur(6px)",
        transform: `translateY(${(1 - pop) * 30}px) scale(${0.92 + pop * 0.08})`, opacity: pop,
        fontFamily: ML, fontWeight: 700, fontSize: 50, lineHeight: 1.5, color: "#fff", textAlign: "center",
      }}>
        {c.text.split(" ").map((w, k) => (
          <span key={k} style={{ color: HL.some((h) => w.includes(h)) ? "#FFD54A" : "#fff" }}>{w}{" "}</span>
        ))}
      </div>
    </div>
  );
};

// ---------------- Map pin ----------------
export const Pin: React.FC<{ at: number; size?: number; color?: string }> = ({ at, size = 110, color = "#FF3B3B" }) => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const s = spring({ frame: f - at, fps, config: { damping: 9, stiffness: 140 } });
  const ring = ((f - at - 10) % 40) / 40;
  return (
    <div style={{ position: "relative", width: size, height: size * 1.3 }}>
      {f - at > 10 && [0, 0.5].map((o) => {
        const r = (ring + o) % 1;
        return <div key={o} style={{
          position: "absolute", left: size / 2 - 60, bottom: -18, width: 120, height: 44, borderRadius: "50%",
          border: `4px solid ${color}`, opacity: (1 - r) * 0.8, transform: `scale(${0.3 + r * 1.4})`,
        }} />;
      })}
      <svg viewBox="0 0 100 130" width={size} height={size * 1.3}
        style={{ position: "absolute", transform: `translateY(${(1 - s) * -260}px) scale(${0.6 + s * 0.4})`, opacity: Math.min(1, s * 3), transformOrigin: "50% 100%", filter: "drop-shadow(0 8px 10px rgba(0,0,0,0.4))" }}>
        <path d="M50 4C26 4 8 22 8 45c0 30 42 79 42 79s42-49 42-79C92 22 74 4 50 4z" fill={color} />
        <circle cx="50" cy="45" r="16" fill="#fff" />
      </svg>
    </div>
  );
};

// ---------------- Photo card with Ken Burns + zoom-through transitions ----------------
export type Shot = { src: string; label: string; from: number; dur: number; kb: [number, number, number, number]; origin?: string };
export const PhotoCard: React.FC<{ shots: Shot[]; enterAt: number; left: number; top: number; width: number; height: number; accent: string }> =
  ({ shots, enterAt, left, top, width, height, accent }) => {
    const f = useCurrentFrame();
    const { fps } = useVideoConfig();
    const e = spring({ frame: f - enterAt, fps, config: { damping: 16, stiffness: 120 } });
    return (
      <div style={{
        position: "absolute", left, top, width, height, borderRadius: 44, overflow: "hidden",
        boxShadow: "0 30px 80px rgba(0,0,0,0.5)", border: "8px solid rgba(255,255,255,0.95)",
        transform: `translateY(${(1 - e) * 120}px) scale(${0.9 + e * 0.1}) rotate(${(1 - e) * -3}deg)`, opacity: e,
        background: "#111",
      }}>
        {shots.map((s, k) => {
          const lf = f - s.from;
          if (lf < -1 || lf > s.dur + 12) return null;
          const fadeIn = k === 0 ? 1 : interpolate(lf, [0, 12], [0, 1], clamp);
          const zoomIn = k === 0 ? 1 : interpolate(lf, [0, 12], [1.18, 1], { ...clamp, easing: Easing.out(Easing.cubic) });
          const prog = interpolate(lf, [0, s.dur + 12], [0, 1], clamp);
          const sc = s.kb[0] + (s.kb[1] - s.kb[0]) * prog;
          const tx = s.kb[2] * prog;
          const ty = s.kb[3] * prog;
          const blur = k === 0 ? 0 : interpolate(lf, [0, 10], [12, 0], clamp);
          return (
            <div key={k} style={{ position: "absolute", inset: 0, opacity: fadeIn }}>
              <Img src={staticFile(`photos/${s.src}`)} style={{
                position: "absolute", width: "100%", height: "100%", objectFit: "cover", objectPosition: s.origin ?? "50% 50%",
                transform: `scale(${sc * zoomIn}) translate(${tx}px, ${ty}px)`, filter: `blur(${blur}px)`,
              }} />
              <div style={{ position: "absolute", left: 0, right: 0, bottom: 0, height: 300, background: "linear-gradient(transparent, rgba(0,0,0,0.75))" }} />
              <LandmarkTag label={s.label} file={s.src} accent={accent} at={s.from + 6} />
            </div>
          );
        })}
      </div>
    );
  };

const LandmarkTag: React.FC<{ label: string; file: string; accent: string; at: number }> = ({ label, file, accent, at }) => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const s = spring({ frame: f - at, fps, config: { damping: 15, stiffness: 140 } });
  const c = (credits as any[]).find((x) => x.file === file);
  return (
    <>
      <div style={{ position: "absolute", left: 34, bottom: 62, transform: `translateX(${(1 - s) * -80}px)`, opacity: s }}>
        <div style={{ display: "inline-block", fontFamily: ML, fontWeight: 700, fontSize: 26, color: "#fff", background: accent, padding: "4px 18px 6px", borderRadius: 30, marginBottom: 10 }}>
          സമീപത്തെ ലാൻഡ്മാർക്ക്
        </div>
        <div style={{ fontFamily: EN, fontWeight: 800, fontSize: 44, color: "#fff", textShadow: "0 3px 12px rgba(0,0,0,0.6)", lineHeight: 1.1 }}>{label}</div>
      </div>
      {c && (
        <div style={{ position: "absolute", left: 36, bottom: 20, fontFamily: EN, fontWeight: 600, fontSize: 17, color: "rgba(255,255,255,0.75)" }}>
          Photo: {c.author} / Wikimedia Commons · {c.license}
        </div>
      )}
    </>
  );
};

// ---------------- Location title ----------------
export const LocationTitle: React.FC<{ place: string; at: number; align: "left" | "right"; accent: string; size?: number }> = ({ place, at, align, accent, size = 92 }) => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const a = spring({ frame: f - at, fps, config: { damping: 14, stiffness: 120 } });
  const b = spring({ frame: f - at - 8, fps, config: { damping: 14, stiffness: 120 } });
  const bar = interpolate(f - at, [4, 20], [0, 1], { ...clamp, easing: Easing.out(Easing.cubic) });
  return (
    <div style={{ textAlign: align, display: "flex", flexDirection: "column", alignItems: align === "left" ? "flex-start" : "flex-end" }}>
      <div style={{ position: "relative", display: "inline-block" }}>
        <div style={{ position: "absolute", left: -10, right: -10, bottom: 10, height: size * 0.34, background: accent, transformOrigin: align === "left" ? "0 50%" : "100% 50%", transform: `scaleX(${bar})`, borderRadius: 8 }} />
        <div style={{ position: "relative", fontFamily: EN, fontWeight: 900, fontSize: size, color: "#fff", lineHeight: 1.05, letterSpacing: 1, transform: `translateY(${(1 - a) * 50}px)`, opacity: a, textShadow: "0 6px 24px rgba(0,0,0,0.45)" }}>
          {place},
        </div>
      </div>
      <div style={{ fontFamily: EN, fontWeight: 800, fontSize: 44, color: "#FFD54A", letterSpacing: 4, marginTop: 6, transform: `translateY(${(1 - b) * 40}px)`, opacity: b, textShadow: "0 4px 16px rgba(0,0,0,0.5)" }}>
        THIRUVANANTHAPURAM
      </div>
    </div>
  );
};

// ---------------- Hostel badge ----------------
export const HostelBadge: React.FC<{ en: string; ml: string; at: number; gradient: string; icon: "female" | "male" }> = ({ en, ml, at, gradient, icon }) => {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const s = spring({ frame: f - at, fps, config: { damping: 11, stiffness: 150 } });
  const shine = interpolate((f - at) % 75, [0, 30], [-120, 520], clamp);
  return (
    <div style={{
      display: "inline-flex", alignItems: "center", gap: 18, padding: "14px 30px 14px 18px", borderRadius: 60,
      background: gradient, boxShadow: "0 14px 36px rgba(0,0,0,0.35)", border: "3px solid rgba(255,255,255,0.85)",
      transform: `scale(${s})`, transformOrigin: "0 50%", position: "relative", overflow: "hidden",
    }}>
      <div style={{ position: "absolute", top: 0, bottom: 0, left: shine, width: 60, background: "linear-gradient(90deg, transparent, rgba(255,255,255,0.45), transparent)", transform: "skewX(-20deg)" }} />
      <div style={{ width: 66, height: 66, borderRadius: 33, background: "rgba(255,255,255,0.95)", display: "flex", alignItems: "center", justifyContent: "center" }}>
        <BuildingIcon size={42} color={icon === "female" ? "#E8407A" : "#2477E0"} />
      </div>
      <div>
        <div style={{ fontFamily: EN, fontWeight: 900, fontSize: 40, color: "#fff", lineHeight: 1.05, letterSpacing: 1 }}>{en}</div>
        <div style={{ fontFamily: ML, fontWeight: 700, fontSize: 26, color: "rgba(255,255,255,0.95)", lineHeight: 1.3 }}>{ml}</div>
      </div>
    </div>
  );
};

export const BuildingIcon: React.FC<{ size: number; color: string }> = ({ size, color }) => (
  <svg viewBox="0 0 48 48" width={size} height={size}>
    <path d="M6 42V18L24 6l18 12v24z" fill={color} />
    <rect x="12" y="20" width="7" height="6" rx="1" fill="#fff" />
    <rect x="29" y="20" width="7" height="6" rx="1" fill="#fff" />
    <rect x="12" y="30" width="7" height="6" rx="1" fill="#fff" />
    <rect x="29" y="30" width="7" height="6" rx="1" fill="#fff" />
    <rect x="21" y="31" width="6" height="11" rx="1" fill="#fff" />
  </svg>
);

export const BedIcon: React.FC<{ size: number; color: string }> = ({ size, color }) => (
  <svg viewBox="0 0 48 48" width={size} height={size}>
    <rect x="4" y="22" width="40" height="12" rx="3" fill={color} />
    <rect x="8" y="15" width="12" height="8" rx="3" fill={color} />
    <rect x="4" y="34" width="4" height="6" fill={color} />
    <rect x="40" y="34" width="4" height="6" fill={color} />
  </svg>
);

export const KeyIcon: React.FC<{ size: number; color: string }> = ({ size, color }) => (
  <svg viewBox="0 0 48 48" width={size} height={size}>
    <circle cx="15" cy="24" r="9" fill="none" stroke={color} strokeWidth="5" />
    <path d="M24 24h18M36 24v7M42 24v5" stroke={color} strokeWidth="5" strokeLinecap="round" />
  </svg>
);

export const PhoneIcon: React.FC<{ size: number; color: string }> = ({ size, color }) => (
  <svg viewBox="0 0 48 48" width={size} height={size}>
    <path d="M14 6l7 9-4 5c2 5 6 9 11 11l5-4 9 7-4 7C24 41 7 24 7 10z" fill={color} />
  </svg>
);

// ---------------- Backgrounds ----------------
export const Bokeh: React.FC<{ seed: number; color: string; count?: number }> = ({ seed, color, count = 14 }) => {
  const f = useCurrentFrame();
  const rnd = (n: number) => { const x = Math.sin(seed * 999 + n * 77.7) * 10000; return x - Math.floor(x); };
  return (
    <>
      {Array.from({ length: count }).map((_, i) => {
        const size = 60 + rnd(i) * 220;
        const x = rnd(i + 1) * 1080;
        const y = ((rnd(i + 2) * 2200 - f * (0.6 + rnd(i + 3) * 1.4)) % 2200 + 2200) % 2200 - 150;
        return <div key={i} style={{ position: "absolute", left: x - size / 2, top: y, width: size, height: size, borderRadius: "50%", background: `radial-gradient(circle, ${color}, transparent 70%)`, opacity: 0.18 + rnd(i + 4) * 0.25 }} />;
      })}
    </>
  );
};
