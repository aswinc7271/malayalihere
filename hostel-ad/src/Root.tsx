import { Composition } from "remotion";
import { HostelAd } from "./HostelAd";
import { FPS, W, H, TOTAL } from "./config";
import "@fontsource/noto-sans-malayalam/500.css";
import "@fontsource/noto-sans-malayalam/700.css";
import "@fontsource/noto-sans-malayalam/800.css";
import "@fontsource/poppins/600.css";
import "@fontsource/poppins/800.css";
import "@fontsource/poppins/900.css";
export const RemotionRoot = () => (
  <Composition id="HostelAd" component={HostelAd} durationInFrames={TOTAL} fps={FPS} width={W} height={H} />
);
