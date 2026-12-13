import {
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type CSSProperties,
  type HTMLAttributes,
  type PointerEvent as ReactPointerEvent,
  type ReactNode,
  type Ref,
} from "react";

const asset = (name: string) => `${import.meta.env.BASE_URL}${name}`;
const ART = asset("album-art.webp");
const WALL = asset("wallpaper.webp");

const tint = {
  orange: "#ff9f0a",
  green: "#30d158",
  red: "#ff453a",
  indigo: "#7d7aff",
  blue: "#0a84ff",
  whatsapp: "#25d366",
};

/* ---------- Artwork tint ---------- */

// Accent colours are sampled from the artwork itself, never hard-coded per track.
const artTints = new Map<string, string>();

function sampleTint(image: HTMLImageElement) {
  const size = 24;
  const canvas = document.createElement("canvas");
  canvas.width = size;
  canvas.height = size;
  const context = canvas.getContext("2d", { willReadFrequently: true });
  if (!context) return "#ffffff";
  context.drawImage(image, 0, 0, size, size);
  const data = context.getImageData(0, 0, size, size).data;
  let r = 0;
  let g = 0;
  let b = 0;
  let total = 0;
  for (let i = 0; i < data.length; i += 4) {
    const max = Math.max(data[i], data[i + 1], data[i + 2]);
    const min = Math.min(data[i], data[i + 1], data[i + 2]);
    const saturation = max ? (max - min) / max : 0;
    // Vivid, bright pixels decide the colour; murky shadows barely count.
    const weight = saturation ** 2 * (max / 255) ** 1.5 + 0.0005;
    r += data[i] * weight;
    g += data[i + 1] * weight;
    b += data[i + 2] * weight;
    total += weight;
  }
  const [h, s] = toHsl(r / total, g / total, b / total);
  // Lift it so it always reads on a black island.
  return `hsl(${Math.round(h)} ${Math.round(Math.max(55, Math.min(95, s * 1.25)))}% 72%)`;
}

function toHsl(r: number, g: number, b: number) {
  r /= 255;
  g /= 255;
  b /= 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return [0, 0, l * 100];
  const d = max - min;
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  const h =
    max === r
      ? ((g - b) / d + (g < b ? 6 : 0)) * 60
      : max === g
        ? ((b - r) / d + 2) * 60
        : ((r - g) / d + 4) * 60;
  return [h, s * 100, l * 100];
}

const artBlurs = new Map<string, string>();
const artLoads = new Map<string, Promise<void>>();

/** Blur once into a tiny bitmap. Scaling it up is free; a live CSS blur re-renders every frame. */
function preBlur(image: HTMLImageElement) {
  const size = 64;
  const canvas = document.createElement("canvas");
  canvas.width = size;
  canvas.height = size;
  const context = canvas.getContext("2d");
  if (!context) return "";
  const side = Math.min(image.naturalWidth, image.naturalHeight);
  context.filter = "blur(5px) saturate(170%)";
  context.drawImage(
    image,
    (image.naturalWidth - side) / 2,
    (image.naturalHeight - side) / 2,
    side,
    side,
    -8,
    -8,
    size + 16,
    size + 16,
  );
  return canvas.toDataURL("image/jpeg", 0.82);
}

function loadArt(src: string) {
  let pending = artLoads.get(src);
  if (!pending) {
    pending = new Promise<void>((resolve) => {
      const image = new Image();
      image.crossOrigin = "anonymous";
      image.onload = () => {
        artTints.set(src, sampleTint(image));
        artBlurs.set(src, preBlur(image));
        resolve();
      };
      image.onerror = () => resolve();
      image.src = src;
    });
    artLoads.set(src, pending);
  }
  return pending;
}

function useArt(src: string | undefined, table: Map<string, string>, fallback: string) {
  const [value, setValue] = useState(() => (src && table.get(src)) || fallback);
  useEffect(() => {
    if (!src) return;
    const cached = table.get(src);
    if (cached) {
      setValue(cached);
      return;
    }
    let live = true;
    loadArt(src).then(() => live && setValue(table.get(src) ?? fallback));
    return () => {
      live = false;
    };
  }, [src]);
  return src ? value : fallback;
}
const useArtTint = (src: string) => useArt(src, artTints, "#ffffff");
const useBlurred = (src?: string) => useArt(src, artBlurs, "");

/* ---------- Glyphs (SF Symbols–style) ---------- */

const line = {
  fill: "none",
  stroke: "currentColor",
  strokeWidth: 2.2,
  strokeLinecap: "round",
  strokeLinejoin: "round",
} as const;
const PHONE =
  "M6.6 2.9c.5-.3 1.2-.2 1.6.3l2.2 2.9c.4.5.4 1.2 0 1.7l-1.3 1.6a.9.9 0 0 0-.1 1 13 13 0 0 0 4.6 4.6.9.9 0 0 0 1-.1l1.6-1.3c.5-.4 1.2-.4 1.7 0l2.9 2.2c.5.4.6 1.1.3 1.6l-1.2 2c-.6 1-1.8 1.5-2.9 1.2C10.4 19.1 4.9 13.6 3.4 7c-.3-1.1.2-2.3 1.2-2.9Z";

const glyphs = {
  play: (
    <path d="M7.5 4.6v14.8a1 1 0 0 0 1.5.87l12.3-7.4a1 1 0 0 0 0-1.73L9 3.73a1 1 0 0 0-1.5.87Z" />
  ),
  pause: (
    <>
      <rect x="5.5" y="4" width="4.6" height="16" rx="1.4" />
      <rect x="13.9" y="4" width="4.6" height="16" rx="1.4" />
    </>
  ),
  backward: (
    <path d="M11.6 6.3v11.4a.8.8 0 0 1-1.27.65l-7.5-5.7a.8.8 0 0 1 0-1.3l7.5-5.7a.8.8 0 0 1 1.27.65Zm9.9 0v11.4a.8.8 0 0 1-1.27.65l-7.5-5.7a.8.8 0 0 1 0-1.3l7.5-5.7a.8.8 0 0 1 1.27.65Z" />
  ),
  forward: (
    <path d="M2.5 6.3v11.4a.8.8 0 0 0 1.27.65l7.5-5.7a.8.8 0 0 0 0-1.3l-7.5-5.7a.8.8 0 0 0-1.27.65Zm9.9 0v11.4a.8.8 0 0 0 1.27.65l7.5-5.7a.8.8 0 0 0 0-1.3l-7.5-5.7a.8.8 0 0 0-1.27.65Z" />
  ),
  xmark: <path {...line} strokeWidth={2.8} d="m6.5 6.5 11 11m0-11-11 11" />,
  phone: <path d={PHONE} />,
  phoneDown: <path d={PHONE} transform="rotate(135 12 12)" />,
  timer: (
    <>
      <circle {...line} cx="12" cy="13.5" r="7.6" />
      <path {...line} d="M12 13.5V9.6M9.6 2.8h4.8M18.4 6.6l1.3-1.3" />
    </>
  ),
  moon: (
    <path d="M20.2 14.9A8.4 8.4 0 0 1 9.1 3.8a.7.7 0 0 0-.9-.86A9.3 9.3 0 1 0 21.06 15.8a.7.7 0 0 0-.86-.9Z" />
  ),
  bolt: (
    <path d="M13.4 2.4 5.5 13.3a.6.6 0 0 0 .49.95h4.9l-1.3 7.1a.3.3 0 0 0 .54.23l7.9-10.9a.6.6 0 0 0-.49-.95h-4.9l1.3-7.1a.3.3 0 0 0-.54-.23Z" />
  ),
  mic: (
    <>
      <rect x="8.5" y="2.5" width="7" height="12" rx="3.5" />
      <path {...line} strokeWidth={2} d="M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v3.5" />
    </>
  ),
  airpods: (
    <path d="M7 3a4.2 4.2 0 0 0-1.4 8.15v8.15a1.7 1.7 0 0 0 3.4 0v-8.6A4.2 4.2 0 0 0 7 3Zm10 0a4.2 4.2 0 0 1 1.4 8.15v8.15a1.7 1.7 0 0 1-3.4 0v-8.6A4.2 4.2 0 0 1 17 3Z" />
  ),
  apple: (
    <path d="M17.6 12.6c0-2 1.7-2.9 1.8-3a4.2 4.2 0 0 0-3.3-1.8c-1.4-.2-2.5.8-3.2.8-.7 0-1.8-.8-3-.8a4.5 4.5 0 0 0-3.8 2.3c-1.6 2.8-.4 6.8 1.2 9 .8 1.1 1.6 2.2 2.8 2.1 1.1 0 1.5-.7 2.9-.7 1.3 0 1.7.7 2.9.7s2-1.1 2.7-2.2c.9-1.3 1.2-2.5 1.3-2.6-.1 0-2.3-.9-2.3-3.8ZM15.2 6.3c.7-.9 1.2-2 1.1-3.1-1 .1-2.2.7-3 1.5-.6.7-1.2 1.9-1 3 1.1.1 2.2-.6 2.9-1.4Z" />
  ),
  wifi: (
    <>
      <path
        {...line}
        strokeWidth={2.3}
        d="M3.5 9.5a12 12 0 0 1 17 0M6.8 12.8a7.4 7.4 0 0 1 10.4 0M10 16a2.9 2.9 0 0 1 4 0"
      />
      <circle cx="12" cy="19" r="1.5" />
    </>
  ),
  battery: (
    <>
      <rect {...line} strokeWidth={1.4} x="2" y="7.5" width="18" height="9" rx="2.6" />
      <rect x="3.8" y="9.3" width="11.5" height="5.4" rx="1.2" />
      <path d="M21.4 10.4v3.2a1.7 1.7 0 0 0 0-3.2Z" />
    </>
  ),
  search: (
    <>
      <circle {...line} cx="10.5" cy="10.5" r="6" />
      <path {...line} d="m15 15 5 5" />
    </>
  ),
  controls: (
    <>
      <rect {...line} strokeWidth={1.8} x="3" y="4.5" width="18" height="6" rx="3" />
      <circle cx="17.9" cy="7.5" r="1.9" />
      <rect {...line} strokeWidth={1.8} x="3" y="13.5" width="18" height="6" rx="3" />
      <circle cx="6.1" cy="16.5" r="1.9" />
    </>
  ),
  windows: <path d="M3 3h8.5v8.5H3zm9.5 0H21v8.5h-8.5zM3 12.5h8.5V21H3zm9.5 0H21V21h-8.5z" />,
  volume: (
    <>
      <path d="M4 9.2h3.2L12 5v14l-4.8-4.2H4Z" />
      <path {...line} strokeWidth={1.8} d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.6 7.6 0 0 1 0 11" />
    </>
  ),
  chevron: <path {...line} strokeWidth={2.6} d="m9 5 7 7-7 7" />,
  check: <path {...line} strokeWidth={3} d="m5 12.5 4.5 4.5L19 7.5" />,
  compress: <path {...line} strokeWidth={2} d="M9 3v6H3m12-6v6h6M9 21v-6H3m12 6v-6h6" />,
  sparkle: (
    <>
      <path d="M11 2.5c.5 4 2.6 6.1 6.5 6.5-3.9.5-6 2.6-6.5 6.5-.5-3.9-2.6-6-6.5-6.5 3.9-.4 6-2.5 6.5-6.5Z" />
      <path d="M18.5 14c.3 2 1.2 2.9 3 3.2-1.8.3-2.7 1.2-3 3.2-.3-2-1.2-2.9-3-3.2 1.8-.3 2.7-1.2 3-3.2Z" />
    </>
  ),
  wand: (
    <>
      <path {...line} strokeWidth={2.2} d="m4 20 11-11" />
      <path {...line} strokeWidth={2.2} d="m13.5 7.5 3 3" />
      <path d="m18.5 2.5.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7Z" />
      <path d="m20.5 9.5.5 1.2 1.2.5-1.2.5-.5 1.2-.5-1.2-1.2-.5 1.2-.5Z" />
    </>
  ),
  photo: (
    <>
      <rect {...line} strokeWidth={2} x="3" y="4.5" width="18" height="15" rx="3" />
      <circle cx="8.5" cy="9.5" r="1.8" />
      <path d="m4.5 18 5-5.5 3.5 3.5 2.5-2.5 4 4.5Z" />
    </>
  ),
  doc: (
    <>
      <path
        {...line}
        strokeWidth={2}
        d="M7.5 3H14l5 5v11.5a1.5 1.5 0 0 1-1.5 1.5h-10A1.5 1.5 0 0 1 6 19.5v-15A1.5 1.5 0 0 1 7.5 3Z"
      />
      <path {...line} strokeWidth={2} d="M14 3v5h5M9 13h6M9 17h4" />
    </>
  ),
  merge: (
    <path
      {...line}
      strokeWidth={2}
      d="M6 3v4.5a4.5 4.5 0 0 0 4.5 4.5h3A4.5 4.5 0 0 0 18 7.5V3M12 12v9m-3.5-3.5L12 21l3.5-3.5"
    />
  ),
  scissors: (
    <>
      <circle {...line} strokeWidth={2} cx="6" cy="6.5" r="3" />
      <circle {...line} strokeWidth={2} cx="6" cy="17.5" r="3" />
      <path {...line} strokeWidth={2} d="M8.6 8.2 20 18M8.6 15.8 20 6" />
    </>
  ),
  pen: (
    <>
      <path d="M16.6 3.4a2.1 2.1 0 0 1 3 3L8.5 17.5l-4 1 1-4Z" />
      <path {...line} strokeWidth={1.8} d="M3 21h18" />
    </>
  ),
  extract: (
    <path
      {...line}
      strokeWidth={2}
      d="M4 8h16v11.5a1.5 1.5 0 0 1-1.5 1.5h-13A1.5 1.5 0 0 1 4 19.5ZM3 4h18v4H3Zm9 7v6m-2.5-2.5L12 17l2.5-2.5"
    />
  ),
  shareUp: (
    <path
      {...line}
      strokeWidth={2}
      d="M12 3v12M8 7l4-4 4 4M7 11H6a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-6a2 2 0 0 0-2-2h-1"
    />
  ),
  heart: (
    <path
      {...line}
      strokeWidth={2}
      d="M12 20s-7.5-4.6-7.5-10A4.3 4.3 0 0 1 12 7.3 4.3 4.3 0 0 1 19.5 10c0 5.4-7.5 10-7.5 10Z"
    />
  ),
  heartFill: (
    <path d="M12 20.5s-8-4.8-8-10.6A4.6 4.6 0 0 1 12 7a4.6 4.6 0 0 1 8 2.9c0 5.8-8 10.6-8 10.6Z" />
  ),
  airplay: (
    <>
      <path
        {...line}
        strokeWidth={2}
        d="M7 17H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-2"
      />
      <path d="m12 13.5 5.2 7H6.8Z" />
    </>
  ),
  message: (
    <path d="M12 4c4.97 0 9 3.13 9 7s-4.03 7-9 7c-.9 0-1.77-.1-2.6-.3L5 19.5l1.1-3.3C4.2 14.9 3 13.1 3 11c0-3.87 4.03-7 9-7Z" />
  ),
  video: (
    <>
      <rect x="2.5" y="6" width="13.5" height="12" rx="3" />
      <path d="m17.5 10.4 3.4-2.3a.7.7 0 0 1 1.1.6v6.6a.7.7 0 0 1-1.1.6l-3.4-2.3Z" />
    </>
  ),
  videoOff: (
    <>
      <rect x="2.5" y="6" width="13.5" height="12" rx="3" />
      <path d="m17.5 10.4 3.4-2.3a.7.7 0 0 1 1.1.6v6.6a.7.7 0 0 1-1.1.6l-3.4-2.3Z" />
      <path {...line} stroke="#fff" strokeWidth={4.4} d="m3.5 3.5 17 17" />
      <path {...line} strokeWidth={2} d="m3.5 3.5 17 17" />
    </>
  ),
  micOff: (
    <>
      <rect x="8.5" y="2.5" width="7" height="12" rx="3.5" />
      <path {...line} strokeWidth={2} d="M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v3.5" />
      <path {...line} stroke="#fff" strokeWidth={4.4} d="m4 3.5 16 17" />
      <path {...line} strokeWidth={2} d="m4 3.5 16 17" />
    </>
  ),
  headset: (
    <>
      <path {...line} strokeWidth={2.2} d="M4 15.5V12a8 8 0 0 1 16 0v3.5" />
      <rect x="2.8" y="13" width="5" height="8" rx="2.2" />
      <rect x="16.2" y="13" width="5" height="8" rx="2.2" />
    </>
  ),
  share: (
    <>
      <rect {...line} strokeWidth={2} x="2.5" y="4" width="19" height="13.5" rx="2.6" />
      <path {...line} strokeWidth={2} d="M12 14V8.2m-2.7 2.5L12 8l2.7 2.7M8 21h8" />
    </>
  ),
  airdrop: (
    <>
      <path {...line} strokeWidth={2} d="M5.6 17.4a8.6 8.6 0 1 1 12.8 0" />
      <path {...line} strokeWidth={2} d="M8.5 14.6a4.6 4.6 0 1 1 7 0" />
      <path d="M12 11.2 8.6 20.5h6.8Z" />
    </>
  ),
  tray: (
    <>
      <path {...line} strokeWidth={2} d="M12 3.5v9m-3.6-3.6 3.6 3.6 3.6-3.6" />
      <path
        {...line}
        strokeWidth={2}
        d="M4 13.5v4A2.5 2.5 0 0 0 6.5 20h11a2.5 2.5 0 0 0 2.5-2.5v-4h-4.2a3.8 3.8 0 0 1-7.6 0Z"
      />
    </>
  ),
  whatsapp: (
    <>
      <path
        {...line}
        strokeWidth={1.9}
        d="M12 3.2a8.8 8.8 0 0 0-7.6 13.2L3.2 20.8l4.5-1.2A8.8 8.8 0 1 0 12 3.2Z"
      />
      <path d="M9.3 7.6c.3 0 .5 0 .7.5l.8 1.9c.1.2 0 .5-.1.7l-.6.7c-.1.1-.1.3 0 .5a7 7 0 0 0 3 2.6c.2.1.4 0 .5-.1l.7-.9c.2-.2.4-.2.6-.1l1.8.9c.3.1.4.3.3.6-.1.9-.9 1.7-1.9 1.8-.8.1-1.9 0-3.6-.8a10 10 0 0 1-4-3.9c-.6-1-.8-2-.5-2.9.2-.8.9-1.4 1.6-1.4Z" />
    </>
  ),
  note: (
    <path d="M18.5 3.4v11.8a3 3 0 1 1-1.8-2.8V7.6l-7.4 1.7v8a3 3 0 1 1-1.8-2.8V6.2c0-.5.3-.9.8-1l9.2-2.2c.5-.1 1 .2 1 .7Z" />
  ),
  back10: (
    <>
      <path {...line} strokeWidth={1.9} d="M8.2 5.4A8 8 0 1 1 4.3 10" />
      <path d="M9.6 2.6 5.4 5.3l4.1 2.9Z" />
      <text
        x="12.6"
        y="16"
        textAnchor="middle"
        fontSize="7.4"
        fontWeight="700"
        fontFamily="inherit"
      >
        10
      </text>
    </>
  ),
  fwd10: (
    <>
      <path {...line} strokeWidth={1.9} d="M15.8 5.4A8 8 0 1 0 19.7 10" />
      <path d="m14.4 2.6 4.2 2.7-4.1 2.9Z" />
      <text
        x="11.4"
        y="16"
        textAnchor="middle"
        fontSize="7.4"
        fontWeight="700"
        fontFamily="inherit"
      >
        10
      </text>
    </>
  ),
  pip: (
    <>
      <rect {...line} strokeWidth={1.9} x="2.5" y="4.5" width="19" height="15" rx="3" />
      <rect x="11.5" y="11.5" width="7.5" height="5.5" rx="1.4" />
    </>
  ),
  captions: (
    <>
      <rect {...line} strokeWidth={1.9} x="2.5" y="5" width="19" height="14" rx="3.2" />
      <text x="12" y="15.2" textAnchor="middle" fontSize="7" fontWeight="800" fontFamily="inherit">
        CC
      </text>
    </>
  ),
  mail: (
    <>
      <rect {...line} strokeWidth={1.9} x="3" y="5.5" width="18" height="13" rx="2.6" />
      <path {...line} strokeWidth={1.9} d="m3.8 7.2 8.2 6 8.2-6" />
    </>
  ),
  reply: <path {...line} strokeWidth={2.2} d="M9.5 6 4 11.5 9.5 17M4.5 11.5H14a6 6 0 0 1 6 6V19" />,
  link: (
    <>
      <path {...line} strokeWidth={2.1} d="M10.5 13.5a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1" />
      <path {...line} strokeWidth={2.1} d="M13.5 10.5a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1" />
    </>
  ),
  eye: (
    <>
      <path
        {...line}
        strokeWidth={1.9}
        d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12Z"
      />
      <circle cx="12" cy="12" r="3.2" />
    </>
  ),
  eyeOff: (
    <>
      <path
        {...line}
        strokeWidth={1.9}
        d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12Z"
      />
      <circle cx="12" cy="12" r="3.2" />
      <path {...line} stroke="#000" strokeWidth={4.2} d="m4 4 16 16" />
      <path {...line} strokeWidth={1.9} d="m4 4 16 16" />
    </>
  ),
  enlarge: <path {...line} strokeWidth={2} d="M14 4h6v6M10 20H4v-6M20 4l-6.5 6.5M4 20l6.5-6.5" />,
  shrink: <path {...line} strokeWidth={2} d="M20 10h-6V4M4 14h6v6M14 10l6.5-6.5M10 14l-6.5 6.5" />,
  download: <path {...line} strokeWidth={2.2} d="M12 4v11m-4.5-4.5L12 15l4.5-4.5M5 19.5h14" />,
  clipboard: (
    <>
      <rect {...line} strokeWidth={1.9} x="5.5" y="5" width="13" height="16" rx="2.6" />
      <rect x="9" y="3" width="6" height="4" rx="1.4" />
    </>
  ),
  send: <path {...line} strokeWidth={2.4} d="M12 19V6m-5.5 5.5L12 6l5.5 5.5" />,
  toNotch: (
    <>
      <rect {...line} strokeWidth={1.9} x="2.5" y="4.5" width="19" height="15" rx="3" />
      <rect x="8.5" y="4.5" width="7" height="3.4" rx="1.2" />
    </>
  ),
  claude: <path {...line} strokeWidth={2.3} d="M12 3.5v17M3.5 12h17M6 6l12 12M18 6 6 18" />,
  orbitGlyph: (
    <>
      <circle {...line} strokeWidth={1.9} cx="12" cy="12" r="8" />
      <circle cx="12" cy="12" r="3" />
      <circle cx="12" cy="4" r="1.8" />
    </>
  ),
  sun: (
    <>
      <circle cx="12" cy="12" r="4.2" />
      <path
        {...line}
        strokeWidth={2}
        d="M12 2.5v2.2M12 19.3v2.2M2.5 12h2.2M19.3 12h2.2M5.3 5.3l1.6 1.6M17.1 17.1l1.6 1.6M5.3 18.7l1.6-1.6M17.1 6.9l1.6-1.6"
      />
    </>
  ),
  keyLight: (
    <>
      <rect {...line} strokeWidth={1.9} x="3" y="11" width="18" height="9" rx="2" />
      <path {...line} strokeWidth={1.9} d="M7.5 17h9M12 3v3M6.5 5l1.5 2M17.5 5 16 7" />
    </>
  ),
  speaker: <path d="M4 9.2h3.3L12.3 5v14l-5-4.2H4Z" />,
  speakerOff: (
    <>
      <path d="M4 9.2h3.3L12.3 5v14l-5-4.2H4Z" />
      <path {...line} strokeWidth={2} d="m15.5 9.5 5 5m0-5-5 5" />
    </>
  ),
  phoneDevice: (
    <>
      <rect {...line} strokeWidth={1.9} x="7" y="2.5" width="10" height="19" rx="2.6" />
      <path {...line} strokeWidth={2} d="M10.5 18.5h3" />
    </>
  ),
  watch: (
    <>
      <rect {...line} strokeWidth={1.9} x="6.5" y="6" width="11" height="12" rx="3" />
      <path {...line} strokeWidth={1.9} d="m9 6 .6-3h4.8l.6 3M9 18l.6 3h4.8l.6-3" />
    </>
  ),
  mouse: (
    <>
      <rect {...line} strokeWidth={1.9} x="7" y="3" width="10" height="18" rx="5" />
      <path {...line} strokeWidth={1.9} d="M12 6.5v3" />
    </>
  ),
  quote: (
    <path d="M5 17.5c0-4.5 1.7-8 5.5-10l1 1.5c-2.3 1.4-3.3 3.2-3.5 5.2H11v3.8H5Zm8.5 0c0-4.5 1.7-8 5.5-10l1 1.5c-2.3 1.4-3.3 3.2-3.5 5.2h2.9v3.8h-5.9Z" />
  ),
  stop: <rect x="6.5" y="6.5" width="11" height="11" rx="2.4" />,
  tick: <path {...line} strokeWidth={1.8} d="m2.5 12.8 3.6 3.6L13 9.5m-2.4 6.9.5.5 7.4-7.4" />,
  magnifier: (
    <>
      <circle {...line} strokeWidth={2} cx="10.5" cy="10.5" r="6.5" />
      <path {...line} strokeWidth={2} d="m15.5 15.5 5 5M10.5 7.5v6m-3-3h6" />
    </>
  ),
};

type GlyphName = keyof typeof glyphs;

function Glyph({ name, size = 16, color }: { name: GlyphName; size?: number; color?: string }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="currentColor"
      style={color ? { color } : undefined}
      aria-hidden="true"
    >
      {glyphs[name]}
    </svg>
  );
}

/* ---------- Island model ---------- */

type ActivityId =
  | "music"
  | "timer"
  | "call"
  | "shelf"
  | "video"
  | "download"
  | "session"
  | "privacy"
  | "record";
type AlertId =
  | "airpods"
  | "charging"
  | "focus"
  | "timerDone"
  | "airdrop"
  | "tool"
  | "callEnded"
  | "replySent"
  | "copied"
  | "screenshot"
  | "downloaded"
  | "toast";
// "shelf" is the dial's center; any other value is a tool id.
type DropTarget = string | null;
type ShelfFile = {
  id: string;
  name: string;
  kind: "pdf" | "image" | "zip" | "doc" | "audio" | "video";
  thumb?: string;
  x: number;
  y: number;
  external?: boolean;
};
type Anchor = "notch" | "float";
type View =
  | { kind: "idle" }
  | { kind: "compact"; id: ActivityId; bubble?: ActivityId }
  | {
      kind: "expanded";
      id: ActivityId;
      variant?: "ringing" | Exclude<CallLayout, "medium">;
      /** Free size for resizable cards, in the same units as the shapes table. */
      box?: { w: number; h: number };
    }
  | { kind: "alert"; id: AlertId }
  | { kind: "share" }
  | { kind: "notify"; replying?: boolean }
  | { kind: "clipboard" }
  | { kind: "stack" }
  | { kind: "hud"; hud: HudKind }
  | { kind: "batteries" }
  | { kind: "command" }
  | {
      kind: "drop";
      target: DropTarget;
      pull: number;
      shift: number;
      spin: number;
      files: ShelfFile[];
    };

const tracks = [
  { title: "Low Tide", artist: "Lumen Coast", length: 214, art: ART },
  { title: "Paper Moons", artist: "Night Arcade", length: 187, art: asset("album-art-2.webp") },
  { title: "Slow Signal", artist: "Evergreen", length: 241, art: asset("album-art-3.webp") },
] as const;
type Track = (typeof tracks)[number];

type Person = { name: string; initials: string; hue: [string, string] };
const people: Record<string, Person> = {
  maya: { name: "Maya Chen", initials: "MC", hue: ["#ffb199", "#ff5e7d"] },
  ravi: { name: "Ravi Patel", initials: "RP", hue: ["#7fd6ff", "#0a84ff"] },
  ana: { name: "Ana Souza", initials: "AS", hue: ["#ffe17a", "#ff9f0a"] },
  leo: { name: "Leo Park", initials: "LP", hue: ["#a8f08f", "#28b463"] },
  kim: { name: "Kim Ito", initials: "KI", hue: ["#dcb3ff", "#8e5cff"] },
  sam: { name: "Sam Rivera", initials: "SR", hue: ["#ff9ec4", "#e5367a"] },
};

type ProviderId = "facetime" | "whatsapp" | "meet" | "discord" | "zoom" | "teams" | "slack";
type Provider = {
  name: string;
  color: string;
  glyph: GlyphName;
  kind: string;
  title: string;
  video: boolean;
  share: boolean;
  people: Person[];
};
// Brand colours only; glyphs are generic so the island keeps one visual language.
const providers: Record<ProviderId, Provider> = {
  facetime: {
    name: "FaceTime",
    color: "#30d158",
    glyph: "phone",
    kind: "FaceTime Audio",
    title: "Maya Chen",
    video: false,
    share: false,
    people: [people.maya],
  },
  whatsapp: {
    name: "WhatsApp",
    color: "#25d366",
    glyph: "phone",
    kind: "WhatsApp voice call",
    title: "Ravi Patel",
    video: false,
    share: false,
    people: [people.ravi],
  },
  meet: {
    name: "Google Meet",
    color: "#00a389",
    glyph: "video",
    kind: "Google Meet · 4 people",
    title: "Design Review",
    video: true,
    share: true,
    people: [people.ana, people.leo, people.kim, people.maya],
  },
  discord: {
    name: "Discord",
    color: "#5865f2",
    glyph: "headset",
    kind: "Discord · Island Club",
    title: "#late-night",
    video: false,
    share: true,
    people: [people.sam, people.leo, people.ravi],
  },
  zoom: {
    name: "Zoom",
    color: "#2d8cff",
    glyph: "video",
    kind: "Zoom meeting · 3 people",
    title: "Weekly Sync",
    video: true,
    share: true,
    people: [people.kim, people.ana, people.sam],
  },
  teams: {
    name: "Teams",
    color: "#7b83eb",
    glyph: "video",
    kind: "Microsoft Teams · 5 people",
    title: "Product Standup",
    video: true,
    share: true,
    people: [people.leo, people.maya, people.kim, people.ravi, people.ana],
  },
  slack: {
    name: "Slack",
    color: "#e01e5a",
    glyph: "headset",
    kind: "Slack huddle · #product",
    title: "Product huddle",
    video: false,
    share: true,
    people: [people.ana, people.sam],
  },
};
const providerIds = Object.keys(providers) as ProviderId[];

type Snapshot = {
  track: Track;
  position: number;
  playing: boolean;
  timerLeft: number;
  timerPaused: boolean;
  callPhase: "ringing" | "live";
  callSeconds: number;
  muted: boolean;
  provider: ProviderId;
  camera: boolean;
  sharing: boolean;
  speaking: number;
  focusOn: boolean;
  shelf: ShelfFile[];
  send: Send | null;
  toolRun: { tool: Tool; files: ShelfFile[] } | null;
  liked: boolean;
  output: string;
  video: { position: number; playing: boolean };
  ended?: { provider: ProviderId; seconds: number; declined: boolean };
  shareFiles: ShelfFile[];
  notes: Note[];
  clips: Clip[];
  downloads: Download[];
  replyTo?: { app: NoteApp; from: string };
  copied?: Clip;
  lastDownload?: { name: string; kind: ShelfFile["kind"] };
  stack: { tab: StackTab; tasks: Task[]; ideas: Idea[] };
  session?: { mode: SessionMode; left: number; length: number; paused: boolean; held: number };
  hud?: { kind: HudKind; level: number };
  privacy?: { app: ProviderId; camera: boolean; mic: boolean };
  record?: { seconds: number; paused: boolean };
  toast?: { glyph: GlyphName; color: string; text: string; detail: string };
  lyrics?: boolean;
  timerTotal?: number;
  /** Board only: what's typed in the command bar. */
  commandDraft?: string;
  /** Board only: freeze progress-driven numbers halfway. */
  midway?: boolean;
  /** Board only: show the scrubber's hover preview at this fraction. */
  seekPreview?: number;
};

const VIDEO = {
  title: "The Long Coast",
  channel: "Northbound Films",
  source: "YouTube",
  length: 1432,
  still: asset("video-still.webp"),
};

type Via = "airdrop" | "whatsapp" | "messages" | "mail" | "discord";
type Send = { via: Via; files: ShelfFile[] };
const sendTargets: Record<
  Via,
  { color: string; to: string; sent: string; glyph: GlyphName; label: string }
> = {
  airdrop: {
    color: tint.blue,
    to: "Maya’s iPhone",
    sent: "Sent to Maya’s iPhone",
    glyph: "airdrop",
    label: "AirDrop",
  },
  messages: {
    color: "#34c759",
    to: "Maya Chen",
    sent: "Sent in Messages",
    glyph: "message",
    label: "Messages",
  },
  mail: {
    color: "#1a8cff",
    to: "ravi@studio.co",
    sent: "Mailed to Ravi",
    glyph: "mail",
    label: "Mail",
  },
  whatsapp: {
    color: tint.whatsapp,
    to: "Maya Chen",
    sent: "Delivered to Maya Chen",
    glyph: "whatsapp",
    label: "WhatsApp",
  },
  discord: {
    color: "#5865f2",
    to: "#late-night",
    sent: "Posted in #late-night",
    glyph: "headset",
    label: "Discord",
  },
};

/* Notifications from any app, including coding agents that are waiting on you. */
type NoteApp = "whatsapp" | "discord" | "mail" | "claude" | "antigravity";
const noteApps: Record<NoteApp, { name: string; color: string; glyph: GlyphName }> = {
  whatsapp: { name: "WhatsApp", color: tint.whatsapp, glyph: "whatsapp" },
  discord: { name: "Discord", color: "#5865f2", glyph: "headset" },
  mail: { name: "Mail", color: "#1a8cff", glyph: "mail" },
  claude: { name: "Claude Code", color: "#d97757", glyph: "claude" },
  antigravity: { name: "Antigravity", color: "#8ab4f8", glyph: "orbitGlyph" },
};
type Note = {
  id: string;
  app: NoteApp;
  from: string;
  person?: Person;
  title?: string;
  text: string;
  time: string;
  replies?: string[];
};

type Clip = {
  id: string;
  kind: "text" | "link" | "image" | "color" | "code";
  value: string;
  source: string;
  time: string;
  /** Screenshots: where on the screen the shot was taken. */
  pos?: string;
};

/** Focus lets coding agents through; study holds everything; breaks hold nothing. */
const heldNotes = (mode: SessionMode, notes: Note[]) =>
  mode === "break"
    ? []
    : notes.filter(
        (note) => mode === "study" || (note.app !== "claude" && note.app !== "antigravity"),
      );

const noteSamples: Record<NoteApp, Omit<Note, "id">> = {
  whatsapp: {
    app: "whatsapp",
    from: "Maya Chen",
    person: people.maya,
    text: "Are we still on for 7? I booked the table by the window.",
    time: "now",
  },
  discord: {
    app: "discord",
    from: "Leo Park",
    person: people.leo,
    title: "#late-night",
    text: "pushed the build, can you check the island on Windows?",
    time: "now",
  },
  mail: {
    app: "mail",
    from: "Ravi Patel",
    person: people.ravi,
    title: "Q3 roadmap review",
    text: "Attached the deck. Let me know what you think before Friday.",
    time: "now",
  },
  claude: {
    app: "claude",
    from: "Claude Code",
    title: "isle · finished",
    text: "Refactored the auth flow. 4 files changed, all tests pass. Open a PR?",
    time: "now",
    replies: ["Yes, open the PR", "Show me the diff", "Run lint first"],
  },
  antigravity: {
    app: "antigravity",
    from: "Antigravity",
    title: "Needs your input",
    text: "Which database should the sync service use: Postgres or SQLite?",
    time: "now",
    replies: ["Postgres", "SQLite", "You decide"],
  },
};

const clipSeed: Clip[] = [
  { id: "c1", kind: "link", value: "https://github.com/isle/notch", source: "Safari", time: "2m" },
  { id: "c2", kind: "code", value: "pnpm exec tsc --noEmit", source: "Terminal", time: "5m" },
  { id: "c3", kind: "color", value: "#ff9f0a", source: "Figma", time: "12m" },
  {
    id: "c4",
    kind: "text",
    value: "Library at 5. Bring the lab notes for chapter 4.",
    source: "Messages",
    time: "1h",
  },
];

/* ---------- Stack: tasks, ideas, focus and study sessions ---------- */

type StackTab = "tasks" | "ideas" | "focus";
type Task = { id: string; text: string; done: boolean; tag?: string };
type Idea = { id: string; text: string };
type SessionMode = "focus" | "study" | "break";
const sessionModes: Record<
  SessionMode,
  { label: string; minutes: number; color: string; note: string }
> = {
  focus: {
    label: "Focus",
    minutes: 25,
    color: tint.indigo,
    note: "Notifications held, agents still get through",
  },
  study: { label: "Study", minutes: 50, color: "#64d2ff", note: "Everything held until the bell" },
  break: { label: "Break", minutes: 5, color: tint.green, note: "Everything comes through" },
};
const taskSeed: Task[] = [
  { id: "t1", text: "Finish lab report, section 3", done: false, tag: "Physics" },
  { id: "t2", text: "Review Claude's auth PR", done: false, tag: "Isle" },
  { id: "t3", text: "Email Prof. Rao about the deadline", done: true },
  { id: "t4", text: "Read chapter 4 before Thursday", done: false, tag: "History" },
];
const ideaSeed: Idea[] = [
  { id: "i1", text: "Notch reacts to the beat, very softly" },
  { id: "i2", text: "Pomodoro that pauses when the miniplayer plays" },
  { id: "i3", text: "Drag text onto the notch to save it here" },
];

/* ---------- System: HUDs, batteries, lyrics, command bar ---------- */

type HudKind = "volume" | "brightness" | "keyboard";
const huds: Record<HudKind, { label: string; glyph: GlyphName }> = {
  volume: { label: "Volume", glyph: "speaker" },
  brightness: { label: "Brightness", glyph: "sun" },
  keyboard: { label: "Keyboard brightness", glyph: "keyLight" },
};

const devices: { name: string; glyph: GlyphName; level: number; charging?: boolean }[] = [
  { name: "AirPods Pro", glyph: "airpods", level: 92, charging: true },
  { name: "iPhone", glyph: "phoneDevice", level: 64 },
  { name: "Watch", glyph: "watch", level: 38 },
  { name: "Mouse", glyph: "mouse", level: 14 },
];

// Original lines for the demo tracks, one every 6 s.
const lyricBook: Record<string, string[]> = {
  "Low Tide": [
    "The water pulls the light out slow",
    "We wait for it to come back home",
    "Low tide, and the sky turns gold",
    "Everything I said, the ocean holds",
  ],
  "Paper Moons": [
    "Neon on the window, rain on the glass",
    "Paper moons we fold and let them pass",
    "Every street a signal, every light a sign",
    "Tell me that the night is yours and mine",
  ],
  "Slow Signal": [
    "Fog between the pines at dawn",
    "A slow signal, still holding on",
    "Every breath a little clearer now",
    "The forest keeps the quiet somehow",
  ],
};
const lyricAt = (title: string, position: number) => {
  const lines = lyricBook[title] ?? [];
  const index = Math.floor(position / 6) % Math.max(1, lines.length);
  return { index, line: lines[index] ?? "", next: lines[(index + 1) % lines.length] ?? "" };
};

const units: Record<string, [string, number]> = {
  m: ["length", 1],
  km: ["length", 1000],
  cm: ["length", 0.01],
  mm: ["length", 0.001],
  mi: ["length", 1609.344],
  ft: ["length", 0.3048],
  in: ["length", 0.0254],
  yd: ["length", 0.9144],
  kg: ["mass", 1],
  g: ["mass", 0.001],
  lb: ["mass", 0.45359237],
  oz: ["mass", 0.028349523],
  kb: ["data", 1e3],
  mb: ["data", 1e6],
  gb: ["data", 1e9],
  tb: ["data", 1e12],
  s: ["time", 1],
  min: ["time", 60],
  h: ["time", 3600],
  day: ["time", 86400],
};
const round = (value: number) => Number(value.toPrecision(6)).toLocaleString("en-US");

type CommandResult = {
  kind: "calc" | "unit" | "timer" | "task" | "session" | "none";
  title: string;
  detail: string;
  glyph: GlyphName;
  color: string;
  value?: number | string;
};

/** What the command bar would do with this text. Pure, so the preview updates as you type. */
function parseCommand(raw: string): CommandResult {
  const text = raw.trim().toLowerCase();
  const none: CommandResult = {
    kind: "none",
    title: "Try “12 * 8”, “5 km in mi”, “timer 25” or “task …”",
    detail: "",
    glyph: "search",
    color: "#8e8e93",
  };
  if (!text) return none;
  const timer = text.match(
    /^(?:timer|t)\s+(\d+(?:\.\d+)?)\s*(m|min|mins|minutes|s|sec|secs|seconds)?$/,
  );
  if (timer) {
    const seconds = Number(timer[1]) * (timer[2]?.startsWith("s") ? 1 : 60);
    return {
      kind: "timer",
      title: `Start a ${fmt(seconds)} timer`,
      detail: "↵ to start",
      glyph: "timer",
      color: tint.orange,
      value: seconds,
    };
  }
  const task = raw.trim().match(/^(?:task|todo|add)\s+(.+)/i);
  if (task)
    return {
      kind: "task",
      title: `Add “${task[1]}”`,
      detail: "↵ to add to Stack",
      glyph: "check",
      color: tint.indigo,
      value: task[1],
    };
  if (/^(focus|study|break)$/.test(text))
    return {
      kind: "session",
      title: `Start a ${sessionModes[text as SessionMode].minutes} min ${text} session`,
      detail: "↵ to start",
      glyph: "moon",
      color: sessionModes[text as SessionMode].color,
      value: text,
    };
  const unit = text.match(/^(-?[\d.]+)\s*([a-z°]+)\s+(?:in|to|as)\s+([a-z°]+)$/);
  if (unit) {
    const amount = Number(unit[1]);
    const [from, to] = [unit[2].replace("°", ""), unit[3].replace("°", "")];
    const temps: Record<string, (v: number) => number> = {
      "c>f": (v) => (v * 9) / 5 + 32,
      "f>c": (v) => ((v - 32) * 5) / 9,
      "c>k": (v) => v + 273.15,
      "k>c": (v) => v - 273.15,
    };
    const temp = temps[`${from}>${to}`];
    if (temp)
      return {
        kind: "unit",
        title: `${round(temp(amount))} °${to.toUpperCase()}`,
        detail: `${amount} °${from.toUpperCase()} · ↵ to copy`,
        glyph: "sparkle",
        color: "#64d2ff",
        value: round(temp(amount)),
      };
    if (units[from] && units[to] && units[from][0] === units[to][0]) {
      const result = (amount * units[from][1]) / units[to][1];
      return {
        kind: "unit",
        title: `${round(result)} ${to}`,
        detail: `${amount} ${from} · ↵ to copy`,
        glyph: "sparkle",
        color: "#64d2ff",
        value: round(result),
      };
    }
  }
  if (/^[\d\s+\-*/().,%^x×]+$/.test(text) && /\d/.test(text) && /[+\-*/^x×%]/.test(text)) {
    try {
      const expression = text
        .replace(/,/g, "")
        .replace(/[x×]/g, "*")
        .replace(/\^/g, "**")
        .replace(/(\d+(?:\.\d+)?)%/g, "($1/100)");
      const result = Function(`"use strict"; return (${expression})`)() as number;
      if (Number.isFinite(result))
        return {
          kind: "calc",
          title: `= ${round(result)}`,
          detail: "↵ to copy",
          glyph: "sparkle",
          color: tint.orange,
          value: round(result),
        };
    } catch {
      /* not maths after all */
    }
  }
  return none;
}

type Download = {
  id: string;
  name: string;
  kind: ShelfFile["kind"];
  size: number;
  progress: number;
  paused: boolean;
};
const filesLabel = (files: ShelfFile[]) =>
  files.length > 1 ? `${files.length} items` : (files[0]?.name ?? "");

type Actions = {
  expand: (id: ActivityId) => void;
  openBubble: (id: ActivityId) => void;
  togglePlay: () => void;
  skip: (direction: 1 | -1) => void;
  toggleTimer: () => void;
  cancelTimer: () => void;
  accept: () => void;
  endCall: () => void;
  toggleMute: () => void;
  toggleCamera: () => void;
  toggleShare: () => void;
  clearShelf: () => void;
  /** Lift files out of the Shelf and drag them into another app. No ids means all of them. */
  pullShelf: (event: ReactPointerEvent<HTMLElement>, ids?: string[]) => void;
  runTool: (id: string) => void;
  seek: (fraction: number) => void;
  toggleLike: () => void;
  toggleOutput: () => void;
  resizeCall: (event: ReactPointerEvent<HTMLElement>, edge: Edge) => void;
  resizeVideo: (event: ReactPointerEvent<HTMLElement>, edge: Edge) => void;
  toggleVideo: () => void;
  shareTo: (via: Via | "link") => void;
  closeShare: () => void;
  replyNote: () => void;
  cancelReply: () => void;
  sendReply: (text: string) => void;
  dismissNote: () => void;
  copyClip: (id: string) => void;
  deleteClip: (id: string) => void;
  clearClips: () => void;
  clipToOrbit: (id: string) => void;
  popOut: () => void;
  toggleDownload: (id: string) => void;
  cancelDownload: (id: string) => void;
  stackTab: (tab: StackTab) => void;
  toggleTask: (id: string) => void;
  addItem: (text: string) => void;
  removeIdea: (id: string) => void;
  startSession: (mode: SessionMode) => void;
  toggleSession: () => void;
  stopSession: () => void;
  setLevel: (kind: HudKind, level: number) => void;
  togglePrivacy: (what: "camera" | "mic") => void;
  toggleLyrics: () => void;
  runCommand: (text: string) => void;
  toggleRecord: () => void;
  stopRecord: () => void;
  seekVideo: (fraction: number) => void;
  skipVideo: (seconds: number) => void;
};

const noop = () => {};
const staticActions: Actions = {
  expand: noop,
  openBubble: noop,
  togglePlay: noop,
  skip: noop,
  toggleTimer: noop,
  cancelTimer: noop,
  accept: noop,
  endCall: noop,
  toggleMute: noop,
  toggleCamera: noop,
  toggleShare: noop,
  clearShelf: noop,
  pullShelf: noop,
  runTool: noop,
  seek: noop,
  toggleLike: noop,
  toggleOutput: noop,
  resizeCall: noop,
  resizeVideo: noop,
  toggleVideo: noop,
  shareTo: noop,
  closeShare: noop,
  replyNote: noop,
  cancelReply: noop,
  sendReply: noop,
  dismissNote: noop,
  copyClip: noop,
  deleteClip: noop,
  clearClips: noop,
  clipToOrbit: noop,
  popOut: noop,
  toggleDownload: noop,
  cancelDownload: noop,
  stackTab: noop,
  toggleTask: noop,
  addItem: noop,
  removeIdea: noop,
  startSession: noop,
  toggleSession: noop,
  stopSession: noop,
  setLevel: noop,
  togglePrivacy: noop,
  toggleLyrics: noop,
  runCommand: noop,
  toggleRecord: noop,
  stopRecord: noop,
  seekVideo: noop,
  skipVideo: noop,
};

const labels: Record<ActivityId, string> = {
  music: "Now Playing",
  timer: "Timer",
  call: "Call",
  shelf: "Shelf",
  video: "Video",
  download: "Downloads",
  session: "Session",
  privacy: "Camera and microphone",
  record: "Screen recording",
};

// Menu bar height and hardware notch width on the 960 × 600 screen canvas.
const BAR = 26;
/*
 * Measured on a 13-inch MacBook Air (M5) at default scaling: screen 1470 × 956 pt, notch 179 × 32 pt.
 * Design units are real points × 26/32, so the menu bar stays 26 and the notch becomes 145 × 26,
 * on a 1194 × 777 screen. Compact pills are notch + wings, so they grow with the notch.
 */
const NOTCH = 145;
const SCREEN_W = 1194;
const SCREEN_H = 777;
const TIMER_MS = 30_000;

// [width, height, bottom radius] while attached to the notch.
const shapes: Record<string, [number, number, number]> = {
  idle: [NOTCH, BAR, 9],
  "compact-music": [261, BAR, 12],
  "compact-timer": [275, BAR, 12],
  "compact-call": [287, BAR, 12],
  "expanded-music": [440, 226, 38],
  "expanded-timer": [400, 100, 30],
  // Live calls come in three sizes you can drag between.
  // Seven designed call layouts. Resizing snaps between them; nothing in between.
  "expanded-call-small": [420, 108, 32],
  "expanded-call-square": [290, 290, 40],
  "expanded-call": [400, 214, 36],
  "expanded-call-wide": [620, 150, 34],
  "expanded-call-tall": [290, 450, 40],
  "expanded-call-large": [440, 334, 38],
  "expanded-call-theater": [640, 420, 38],
  "alert-callEnded": [325, BAR, 12],
  "alert-replySent": [325, BAR, 12],
  "alert-copied": [325, BAR, 12],
  "alert-screenshot": [325, BAR, 12],
  "alert-downloaded": [345, BAR, 12],
  share: [460, 152, 34],
  notify: [420, 118, 34],
  "notify-reply": [420, 196, 34],
  clipboard: [480, 200, 36],
  stack: [460, 290, 36],
  "compact-session": [275, BAR, 12],
  hud: [345, BAR, 12],
  batteries: [460, 136, 34],
  command: [480, 128, 34],
  "compact-privacy": [275, BAR, 12],
  "expanded-privacy": [460, 108, 32],
  "compact-record": [275, BAR, 12],
  "expanded-record": [400, 100, 30],
  "alert-toast": [345, BAR, 12],
  "expanded-session": [400, 100, 30],
  "compact-download": [275, BAR, 12],
  "expanded-download": [440, 214, 36],
  "expanded-call-ringing": [440, 108, 32],
  "alert-airpods": [344, 92, 28],
  "alert-charging": [345, BAR, 12],
  "alert-focus": [325, BAR, 12],
  "alert-timerDone": [325, BAR, 12],
  "compact-shelf": [275, BAR, 12],
  "compact-video": [275, BAR, 12],
  "expanded-video": [440, 354, 38],
  "expanded-shelf": [420, 166, 34],
  "alert-airdrop": [384, 92, 28],
  "alert-tool": [384, 92, 28],
};

function keyOf(view: View) {
  if (view.kind === "idle" || view.kind === "drop" || view.kind === "share") return view.kind;
  if (
    view.kind === "clipboard" ||
    view.kind === "stack" ||
    view.kind === "hud" ||
    view.kind === "batteries" ||
    view.kind === "command"
  )
    return view.kind;
  if (view.kind === "notify") return view.replying ? "notify-reply" : "notify";
  if (view.kind === "expanded" && view.variant) return `expanded-${view.id}-${view.variant}`;
  return `${view.kind}-${view.id}`;
}

// Orbit's full diameter on the screen canvas.
const ORBIT_D = 250;

// Space between the hardware notch and a detached card.
const DETACH_GAP = 10;
// How far a card must be pulled before it tears free of the notch.
const TEAR_Y = 64;
const TEAR_X = 150;

function measure(view: View, anchor: Anchor, detach = true) {
  // While a file approaches, the drop zone widens with proximity.
  // A dropped file turns the island into Orbit, a round tool dial that grows as the file nears.
  const orbit = ORBIT_D - 40 + 40 * (view.kind === "drop" ? view.pull : 0);
  const base = view.kind === "drop" ? [orbit, orbit + 20, orbit / 2] : shapes[keyOf(view)];
  const box = view.kind === "expanded" ? view.box : undefined;
  const [w, h, r] = box ? [box.w, box.h, base[2]] : base;
  const tall = h > BAR;
  if (anchor === "notch") {
    // Detached: the notch goes back to being hardware and a free-floating card drops below it.
    if (detach && tall)
      return {
        w,
        h: h - BAR - 10 + 16,
        r,
        rt: r,
        y: BAR + DETACH_GAP,
        nw: NOTCH,
        inset: 16,
        gap: NOTCH,
        row: BAR,
        bubble: 22,
      };
    return { w, h, r, rt: 0, y: 0, nw: w, inset: BAR + 10, gap: NOTCH, row: BAR, bubble: 22 };
  }
  const fr = tall ? r : 16;
  return {
    w: view.kind === "idle" ? 80 : tall ? w : w - NOTCH + 44,
    h: tall ? h - BAR + 6 : 32,
    r: fr,
    rt: fr,
    y: 0,
    nw: 0,
    inset: 16,
    gap: 44,
    row: 32,
    bubble: 32,
  };
}

function fmt(seconds: number) {
  const s = Math.max(0, Math.floor(seconds));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
}

/* ---------- Motion ---------- */

// The same spring as CSS --spring, for Web Animations.
const SPRING_EASE =
  "linear(0, 0.006, 0.025 2.8%, 0.101 6.1%, 0.539 18.9%, 0.721 25.3%, 0.849 31.5%, 0.937 38.1%, 0.968 41.8%, 0.991 45.7%, 1.006 50.1%, 1.015 55%, 1.017 63.9%, 1.001 85.9%, 1)";
const morphEasing =
  typeof CSS !== "undefined" && CSS.supports("transition-timing-function", "linear(0, 1)")
    ? SPRING_EASE
    : "cubic-bezier(0.3, 1.25, 0.5, 1)";

type SpringParams = { k: number; c: number };
// SwiftUI-style spring: response (seconds) and damping fraction, with unit mass.
const spring = (response: number, damping: number): SpringParams => ({
  k: ((2 * Math.PI) / response) ** 2,
  c: (4 * Math.PI * damping) / response,
});
// Width is a little bouncier than height, so the island stretches out before it settles.
const GROW = { w: spring(0.5, 0.64), h: spring(0.55, 0.72) };
const SHRINK = { w: spring(0.44, 0.78), h: spring(0.42, 0.82) };

type Axis = { x: number; v: number; to: number; p: SpringParams };

function stepAxis(axis: Axis, dt: number) {
  const force = -axis.p.k * (axis.x - axis.to) - axis.p.c * axis.v;
  axis.v += force * dt;
  axis.x += axis.v * dt;
  return Math.abs(axis.x - axis.to) < 0.25 && Math.abs(axis.v) < 2;
}

/**
 * Drives the island's size and corner radius with real spring physics. Velocity carries
 * over when a new target arrives mid-flight, so quick interactions stay fluid.
 */
type ShapeTarget = {
  w: number;
  h: number;
  r: number;
  rt: number;
  y: number;
  nw: number;
  dh: number;
};
type ShapeKey = keyof ShapeTarget;
const SHAPE_KEYS: ShapeKey[] = ["w", "h", "r", "rt", "y", "nw", "dh"];
// Horizontal axes use the bouncier width spring; vertical ones the height spring.
const isWide = (key: ShapeKey) => key === "w" || key === "nw";

function useShapeSpring(
  ref: { current: HTMLDivElement | null },
  target: ShapeTarget,
  animate: boolean,
  jumpKey = 0,
) {
  const state = useRef<Record<ShapeKey, Axis> | null>(null);
  const frame = useRef(0);
  const lastJump = useRef(jumpKey);

  useLayoutEffect(() => {
    const element = ref.current;
    if (!element) return;
    const apply = () => {
      const s = state.current!;
      const height = Math.max(0, s.h.x);
      const half = height / 2;
      element.style.width = `${Math.max(0, s.w.x)}px`;
      element.style.height = `${height}px`;
      element.style.setProperty("--rl", `${Math.min(Math.max(0, s.r.x), half)}px`);
      element.style.setProperty("--rt", `${Math.min(Math.max(0, s.rt.x), half)}px`);
      element.style.setProperty("--y", `${s.y.x}px`);
      element.style.setProperty("--nw", `${Math.max(0, s.nw.x)}px`);
      element.style.setProperty("--dh", `${Math.max(0, s.dh.x)}px`);
    };
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    // A new jumpKey teleports the shape, e.g. when a card is handed off to a pinned copy.
    const jumped = lastJump.current !== jumpKey;
    lastJump.current = jumpKey;
    if (!state.current || !animate || reduced || jumped) {
      state.current = Object.fromEntries(
        SHAPE_KEYS.map((key) => [key, { x: target[key], v: 0, to: target[key], p: GROW.h }]),
      ) as Record<ShapeKey, Axis>;
      cancelAnimationFrame(frame.current);
      frame.current = 0;
      apply();
      return;
    }
    const s = state.current;
    const set = growing(target.w, target.h, s) ? GROW : SHRINK;
    for (const key of SHAPE_KEYS) {
      s[key].to = target[key];
      s[key].p = isWide(key) ? set.w : set.h;
    }
    if (frame.current) return;
    let last = performance.now();
    const tick = (time: number) => {
      const dt = Math.min(1 / 30, (time - last) / 1000);
      last = time;
      let settled = true;
      for (const key of SHAPE_KEYS) {
        let axisSettled = false;
        for (let i = 0; i < 4; i++) axisSettled = stepAxis(s[key], dt / 4);
        if (!axisSettled) settled = false;
      }
      if (settled) {
        for (const key of SHAPE_KEYS) {
          s[key].x = s[key].to;
          s[key].v = 0;
        }
        frame.current = 0;
        apply();
        return;
      }
      apply();
      frame.current = requestAnimationFrame(tick);
    };
    frame.current = requestAnimationFrame(tick);
  }, [target.w, target.h, target.r, target.rt, target.y, target.nw, target.dh, animate, jumpKey]);

  useEffect(() => () => cancelAnimationFrame(frame.current), []);
}

function growing(w: number, h: number, s: { w: Axis; h: Axis }) {
  return w * h > s.w.to * s.h.to;
}

type MorphRect = { cx: number; cy: number; h: number };

/** Positions of matched elements, relative to the island's top center, in unscaled px. */
function measureMorphs(root: HTMLElement) {
  const box = root.getBoundingClientRect();
  const scale = box.width / (root.offsetWidth || 1) || 1;
  const centerX = box.left + box.width / 2;
  const rects = new Map<string, MorphRect>();
  const nodes = new Map<string, HTMLElement>();
  root
    .querySelectorAll<HTMLElement>(
      ".island-layer:not(.ghost) [data-morph], .island-minimal [data-morph]",
    )
    .forEach((node) => {
      const b = node.getBoundingClientRect();
      const name = node.dataset.morph!;
      rects.set(name, {
        cx: (b.left + b.width / 2 - centerX) / scale,
        cy: (b.top + b.height / 2 - box.top) / scale,
        h: b.height / scale,
      });
      nodes.set(name, node);
    });
  return { rects, nodes };
}

/* ---------- Island parts ---------- */

/** Numbers roll digit by digit, like SwiftUI's numeric text transition. */
function Digits({
  value,
  morph,
  color,
  className = "",
}: {
  value: string;
  morph?: string;
  color?: string;
  className?: string;
}) {
  const mounted = useRef(false);
  useEffect(() => {
    mounted.current = true;
  }, []);
  return (
    <span
      className={`digits num ${className}`}
      data-morph={morph}
      style={color ? { color } : undefined}
    >
      {[...value].map((char, index) => (
        <span key={`${index}-${char}`} className={mounted.current ? "digit roll" : "digit"}>
          {char}
        </span>
      ))}
    </span>
  );
}

function Waveform({
  playing,
  color,
  height = 14,
  morph,
  className = "",
}: {
  playing: boolean;
  color: string;
  height?: number;
  morph?: string;
  className?: string;
}) {
  return (
    <span
      className={`wave ${className}`}
      data-playing={playing}
      data-morph={morph}
      style={{ color, height }}
      aria-hidden="true"
    >
      <i />
      <i />
      <i />
      <i />
      <i />
    </span>
  );
}

function Ring({ value, color, label }: { value: number; color: string; label: string }) {
  return (
    <span className="battery-ring" aria-hidden="true">
      <svg viewBox="0 0 36 36" width="36" height="36">
        <circle
          cx="18"
          cy="18"
          r="15"
          fill="none"
          stroke="rgba(255,255,255,.16)"
          strokeWidth="3.4"
        />
        <circle
          className="battery-ring-fill"
          cx="18"
          cy="18"
          r="15"
          fill="none"
          stroke={color}
          strokeWidth="3.4"
          strokeLinecap="round"
          pathLength="100"
          strokeDasharray={`${value} 100`}
          transform="rotate(-90 18 18)"
        />
      </svg>
      <span>{label}</span>
    </span>
  );
}

function BatteryCharging() {
  return (
    <svg width="27" height="13" viewBox="0 0 27 13" aria-hidden="true">
      <rect
        x=".7"
        y=".7"
        width="22.6"
        height="11.6"
        rx="3.4"
        fill="none"
        stroke={tint.green}
        strokeOpacity=".5"
        strokeWidth="1.2"
      />
      <rect
        className="battery-fill"
        x="2.4"
        y="2.4"
        width="16.4"
        height="8.2"
        rx="1.8"
        fill={tint.green}
      />
      <path d="M24.8 4.4v4.2a2.1 2.1 0 0 0 0-4.2Z" fill={tint.green} fillOpacity=".5" />
      <path d="m12.6 1.6-4.2 5.6h3l-.9 4.2 4.4-5.8h-3.1Z" fill="#000" />
    </svg>
  );
}

const fileStyle = {
  pdf: ["#ff453a", "PDF"],
  zip: ["#8e8e93", "ZIP"],
  doc: ["#0a84ff", "DOC"],
  image: ["#30d158", "PNG"],
  audio: ["#ff2d55", "MP3"],
  video: ["#5e5ce6", "MP4"],
} as const;

function FileIcon({ file, size = 48 }: { file: ShelfFile; size?: number }) {
  if (file.kind === "image" && file.thumb)
    return (
      <span
        className="file-thumb"
        style={{ width: size, height: size * 0.76, backgroundImage: `url(${file.thumb})` }}
        aria-hidden="true"
      />
    );
  const [color, label] = fileStyle[file.kind];
  return (
    <svg
      className="file-icon"
      width={size * 0.78}
      height={size}
      viewBox="0 0 39 50"
      aria-hidden="true"
    >
      <path
        d="M4 .5h21.5L38.5 13.5V46a3.5 3.5 0 0 1-3.5 3.5H4A3.5 3.5 0 0 1 .5 46V4A3.5 3.5 0 0 1 4 .5Z"
        fill="#fff"
      />
      <path d="M25.5.5V10a3.5 3.5 0 0 0 3.5 3.5h9.5Z" fill="#d8d8dd" />
      {file.kind === "zip" && (
        <path d="M17 3h3v3h-3zm2 3h3v3h-3zm-2 3h3v3h-3zm2 3h3v3h-3zm-2 3h3v3h-3z" fill="#aeaeb2" />
      )}
      <rect x="4" y="29" width="31" height="11" rx="2.5" fill={color} />
      <text
        x="19.5"
        y="37.3"
        textAnchor="middle"
        fontSize="7.6"
        fontWeight="700"
        fill="#fff"
        fontFamily="inherit"
      >
        {label}
      </text>
    </svg>
  );
}

function FileStack({ files, size }: { files: ShelfFile[]; size: number }) {
  return (
    <span className="file-stack" data-morph="shelf-stack">
      {files.slice(-2).map((file) => (
        <FileIcon key={file.id} file={file} size={size} />
      ))}
    </span>
  );
}

type Tool = { id: string; label: string; glyph: GlyphName; color: string; done: string };
const tool = (id: string, label: string, glyph: GlyphName, color: string, done: string): Tool => ({
  id,
  label,
  glyph,
  color,
  done,
});
const tools = {
  compress: tool("compress", "Compress", "compress", "#ff9f0a", "Compressed · 68% smaller"),
  upscale: tool("upscale", "Upscale 4×", "sparkle", "#bf5af2", "Upscaled to 4096 × 2304"),
  removeBg: tool("removeBg", "Remove background", "wand", "#64d2ff", "Background removed"),
  wallpaper: tool("wallpaper", "Make wallpaper", "photo", "#30d158", "Set as your wallpaper"),
  toPdf: tool("toPdf", "Make PDF", "doc", "#ff453a", "Saved as PDF"),
  merge: tool("merge", "Merge PDFs", "merge", "#ff375f", "Merged 3 files into one"),
  split: tool("split", "Split pages", "scissors", "#ffd60a", "Split into 6 pages"),
  toImages: tool("toImages", "Export images", "photo", "#30d158", "Exported 6 images"),
  sign: tool("sign", "Sign", "pen", "#7d7aff", "Signed and saved"),
  extract: tool("extract", "Extract", "extract", "#ffd60a", "Extracted 24 files"),
  trim: tool("trim", "Trim", "scissors", "#ffd60a", "Trimmed to 0:30"),
  transcribe: tool("transcribe", "Transcribe", "message", "#64d2ff", "Transcript ready"),
  toGif: tool("toGif", "Make GIF", "photo", "#bf5af2", "GIF ready · 2.1 MB"),
  airdrop: tool("airdrop", "AirDrop", "airdrop", "#0a84ff", ""),
  whatsapp: tool("whatsapp", "WhatsApp", "whatsapp", tint.whatsapp, ""),
  archive: tool("archive", "Make archive", "compress", "#ff9f0a", "Archived into one .zip"),
  share: tool("share", "Share", "shareUp", "#98989d", "Link copied"),
};
// Tools adapt to what you drop, like a right-click menu that already knows the file.
const toolSets: Record<ShelfFile["kind"], Tool[]> = {
  image: [
    tools.compress,
    tools.upscale,
    tools.removeBg,
    tools.wallpaper,
    tools.toPdf,
    tools.airdrop,
    tools.whatsapp,
    tools.share,
  ],
  pdf: [
    tools.compress,
    tools.merge,
    tools.split,
    tools.toImages,
    tools.sign,
    tools.airdrop,
    tools.whatsapp,
    tools.share,
  ],
  zip: [tools.extract, tools.compress, tools.airdrop, tools.whatsapp, tools.share],
  doc: [tools.toPdf, tools.compress, tools.airdrop, tools.whatsapp, tools.share],
  audio: [tools.compress, tools.trim, tools.transcribe, tools.airdrop, tools.whatsapp, tools.share],
  video: [
    tools.compress,
    tools.trim,
    tools.toGif,
    tools.transcribe,
    tools.airdrop,
    tools.whatsapp,
    tools.share,
  ],
};

/** Tools for a selection: one kind keeps its own set, a mix gets what works for everything. */
function toolsFor(files: ShelfFile[]): Tool[] {
  const kinds = new Set(files.map((file) => file.kind));
  if (kinds.size === 1) {
    const list = toolSets[files[0].kind];
    if (files.length > 1 && files[0].kind === "image")
      return list.map((item) =>
        item.id === "toPdf" ? { ...item, label: "Combine to PDF" } : item,
      );
    return files.length > 1 || files[0].kind !== "pdf"
      ? list
      : list.filter((item) => item.id !== "merge");
  }
  return [tools.archive, tools.toPdf, tools.airdrop, tools.whatsapp, tools.share];
}

/** Which part of the dial a point is over. The dial sways toward the pointer as it moves. */
function orbitPick(x: number, y: number, top: number, list: Tool[]) {
  const cx = NOTCH_X;
  const cy = top + ORBIT_D / 2;
  const dx = x - cx;
  const dy = y - cy;
  const distance = Math.hypot(dx, dy);
  const inside = distance < ORBIT_D / 2 + 30;
  if (!inside) return { inside, target: null as DropTarget, spin: 0 };
  const angle = ((Math.atan2(dy, dx) * 180) / Math.PI + 90 + 360) % 360; // 0° at the top, clockwise
  const spin = Math.sin((angle * Math.PI) / 180) * 22;
  if (distance < 52) return { inside, target: "shelf" as DropTarget, spin };
  const step = 360 / list.length;
  let best = list[0].id;
  let closest = 360;
  list.forEach((item, index) => {
    const at = (index * step + spin + 360) % 360;
    const gap = Math.min(Math.abs(at - angle), 360 - Math.abs(at - angle));
    if (gap < closest) {
      closest = gap;
      best = item.id;
    }
  });
  return { inside, target: best as DropTarget, spin };
}

function Orbit({ view, actions }: { view: Extract<View, { kind: "drop" }>; actions: Actions }) {
  const list = toolsFor(view.files);
  const step = 360 / list.length;
  const active = list.find((item) => item.id === view.target);
  const onShelf = view.target === "shelf";
  const many = view.files.length > 1;
  return (
    <div
      className="panel orbit"
      style={{ "--spin": `${view.spin}deg`, "--tint": active?.color ?? "#ffffff" } as CSSProperties}
    >
      <span className="orbit-glow" data-lit={!!view.target} />
      <span className="orbit-ticks" />
      <div className="orbit-ring">
        {list.map((item, index) => (
          <button
            key={item.id}
            type="button"
            className="orbit-tool"
            data-active={item.id === view.target}
            style={
              {
                "--a": `${index * step}deg`,
                "--c": item.color,
                animationDelay: `${0.05 + index * 0.035}s`,
              } as CSSProperties
            }
            aria-label={item.label}
            onClick={() => actions.runTool(item.id)}
          >
            <span className="orbit-icon">
              <Glyph name={item.glyph} size={18} />
            </span>
          </button>
        ))}
      </div>
      <button
        type="button"
        className="orbit-core"
        data-active={onShelf}
        aria-label="Keep on Shelf"
        onClick={() => actions.runTool("shelf")}
      >
        {many ? (
          <span className="core-stack">
            {view.files.slice(0, 3).map((file, index) => (
              <span key={file.id} style={{ "--i": index } as CSSProperties}>
                <FileIcon file={file} size={30} />
              </span>
            ))}
            <span className="count-badge">{view.files.length}</span>
          </span>
        ) : (
          <FileIcon file={view.files[0]} size={34} />
        )}
        <strong key={view.target ?? "none"}>
          {active ? active.label : onShelf ? "Keep on Shelf" : "Pick a tool"}
        </strong>
        <span>{many ? `${view.files.length} files` : view.files[0].name || "Your file"}</span>
      </button>
    </div>
  );
}

function ShelfPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  return (
    <div className="panel shelf-panel">
      <div className="shelf-head fx">
        <button
          type="button"
          className="shelf-all"
          aria-label={`Drag all ${snap.shelf.length} items out`}
          onPointerDown={(event) => actions.pullShelf(event)}
        >
          <FileStack files={snap.shelf} size={15} />
          Drag all
        </button>
        <span className="shelf-title">
          Shelf <b className="num">{snap.shelf.length}</b>
        </span>
        <button type="button" onClick={actions.clearShelf}>
          Clear
        </button>
      </div>
      <div className="shelf-files" data-morph="shelf-stack">
        {snap.shelf.slice(-4).map((file) => (
          <button
            type="button"
            className="shelf-file"
            key={file.id}
            title={file.name}
            aria-label={`${file.name}. Drag out of the Shelf`}
            onPointerDown={(event) => actions.pullShelf(event, [file.id])}
          >
            <FileIcon file={file} size={42} />
            <span>{file.name}</span>
          </button>
        ))}
      </div>
    </div>
  );
}

function ProviderBadge({ id, size = 18 }: { id: ProviderId; size?: number }) {
  const provider = providers[id];
  return (
    <span
      className="provider-badge"
      style={{ width: size, height: size, borderRadius: size * 0.3, background: provider.color }}
      aria-hidden="true"
    >
      <Glyph name={provider.glyph} size={Math.round(size * 0.62)} color="#fff" />
    </span>
  );
}

function Avatar({
  person,
  size,
  speaking,
  color,
}: {
  person: Person;
  size: number;
  speaking?: boolean;
  color?: string;
}) {
  return (
    <span
      className="avatar"
      data-speaking={speaking}
      style={
        {
          width: size,
          height: size,
          fontSize: size * 0.36,
          background: `linear-gradient(${person.hue[0]}, ${person.hue[1]})`,
          "--ring": color,
        } as CSSProperties
      }
      aria-hidden="true"
    >
      {person.initials}
    </span>
  );
}

function AvatarStack({
  list,
  size,
  speaking = -1,
  color,
  max = 3,
}: {
  list: Person[];
  size: number;
  speaking?: number;
  color?: string;
  max?: number;
}) {
  const shown = list.slice(0, max);
  const extra = list.length - shown.length;
  return (
    <span className="avatar-stack">
      {shown.map((person, index) => (
        <Avatar
          key={person.name}
          person={person}
          size={size}
          speaking={index === speaking}
          color={color}
        />
      ))}
      {extra > 0 && (
        <span
          className="avatar avatar-more"
          style={{ width: size, height: size, fontSize: size * 0.34 }}
        >
          +{extra}
        </span>
      )}
    </span>
  );
}

function compactParts(id: ActivityId, snap: Snapshot) {
  if (id === "shelf") {
    const count = snap.shelf.length;
    return {
      label: `Shelf, ${count} ${count === 1 ? "item" : "items"}`,
      lead: <FileStack files={snap.shelf} size={17} />,
      trail: (
        <span className="shelf-count">
          <Digits value={String(count)} /> {count === 1 ? "item" : "items"}
        </span>
      ),
    };
  }
  if (id === "music")
    return {
      label: `${labels.music}, ${snap.track.title}`,
      lead: (
        <img
          className="cmp-art"
          data-morph="music-art"
          src={snap.track.art}
          alt=""
          width={18}
          height={18}
        />
      ),
      trail: <Waveform playing={snap.playing} color="var(--art)" morph="music-wave" />,
    };
  if (id === "privacy" && snap.privacy)
    return {
      label: `${providers[snap.privacy.app].name} is using your camera or microphone`,
      lead: (
        <span className="glyph-wrap" data-morph="privacy-app">
          <ProviderBadge id={snap.privacy.app} size={17} />
        </span>
      ),
      trail: (
        <span className="privacy-dots" data-morph="privacy-dots">
          {snap.privacy.camera && <i className="dot-cam" />}
          {snap.privacy.mic && <i className="dot-mic" />}
        </span>
      ),
    };
  if (id === "record" && snap.record)
    return {
      label: `Screen recording, ${fmt(snap.record.seconds)}`,
      lead: (
        <>
          <span className="rec-dot" data-morph="rec-dot" data-paused={snap.record.paused} />
          <span className="alert-text rec-label">{snap.record.paused ? "Paused" : "REC"}</span>
        </>
      ),
      trail: <Digits value={fmt(snap.record.seconds)} morph="record-time" color={tint.red} />,
    };
  if (id === "session" && snap.session) {
    const info = sessionModes[snap.session.mode];
    return {
      label: `${info.label} session, ${fmt(Math.ceil(snap.session.left / 1000))} left`,
      lead: (
        <>
          <ProgressRing
            value={1 - snap.session.left / snap.session.length}
            size={16}
            color={info.color}
            morph="session-ring"
          />
          <span className="alert-text" style={{ color: info.color }}>
            {info.label}
          </span>
        </>
      ),
      trail: (
        <Digits
          value={fmt(Math.ceil(snap.session.left / 1000))}
          morph="session-time"
          color={info.color}
        />
      ),
    };
  }
  if (id === "download") {
    const total =
      snap.downloads.reduce((sum, item) => sum + item.progress, 0) /
      Math.max(1, snap.downloads.length);
    return {
      label: `Downloads, ${Math.round(total * 100)} percent`,
      lead: (
        <>
          <ProgressRing value={total} size={16} morph="dl-ring" />
          {snap.downloads.length > 1 && (
            <span className="pill-dim num">{snap.downloads.length}</span>
          )}
        </>
      ),
      trail: <Digits value={`${Math.round(total * 100)}%`} morph="dl-pct" color={tint.blue} />,
    };
  }
  if (id === "video")
    return {
      label: `${VIDEO.title}, ${fmt(snap.video.position)}`,
      lead: (
        <span
          className="cmp-video"
          data-morph="video-art"
          style={videoFrame(snap.video.position / VIDEO.length)}
        />
      ),
      trail: (
        <Digits
          value={`-${fmt(VIDEO.length - snap.video.position)}`}
          morph="video-time"
          color="var(--vid)"
        />
      ),
    };
  if (id === "timer") {
    return {
      label: `Timer, ${fmt(Math.ceil(snap.timerLeft / 1000))}`,
      lead: (
        <span className="glyph-wrap" data-morph="timer-icon">
          <Glyph name="timer" size={16} color={tint.orange} />
        </span>
      ),
      trail: (
        <Digits
          value={fmt(Math.ceil(snap.timerLeft / 1000))}
          morph="timer-time"
          color={tint.orange}
        />
      ),
    };
  }
  const provider = providers[snap.provider];
  return {
    label: `${provider.name} call, ${provider.title}, ${fmt(snap.callSeconds)}`,
    lead: (
      <>
        <span className="glyph-wrap" data-morph="call-icon">
          <ProviderBadge id={snap.provider} size={17} />
        </span>
        <Digits value={fmt(snap.callSeconds)} morph="call-time" color={provider.color} />
      </>
    ),
    trail: <Waveform playing={!snap.muted} color={provider.color} morph="call-wave" />,
  };
}

function minimal(id: ActivityId, snap: Snapshot) {
  if (id === "shelf") return <FileStack files={snap.shelf.slice(-1)} size={13} />;
  if (id === "music")
    return (
      <img
        className="min-art"
        data-morph="music-art"
        src={snap.track.art}
        alt=""
        width={16}
        height={16}
      />
    );
  if (id === "privacy" && snap.privacy)
    return (
      <span className="privacy-dots" data-morph="privacy-dots">
        {snap.privacy.camera && <i className="dot-cam" />}
        {snap.privacy.mic && <i className="dot-mic" />}
      </span>
    );
  if (id === "record" && snap.record)
    return <span className="rec-dot" data-morph="rec-dot" data-paused={snap.record.paused} />;
  if (id === "session" && snap.session)
    return (
      <ProgressRing
        value={1 - snap.session.left / snap.session.length}
        size={15}
        color={sessionModes[snap.session.mode].color}
        morph="session-ring"
      />
    );
  if (id === "download")
    return (
      <ProgressRing
        value={
          snap.downloads.reduce((sum, item) => sum + item.progress, 0) /
          Math.max(1, snap.downloads.length)
        }
        size={15}
        morph="dl-ring"
      />
    );
  if (id === "video")
    return (
      <span
        className="min-art min-video"
        data-morph="video-art"
        style={videoFrame(snap.video.position / VIDEO.length)}
      />
    );
  if (id === "timer")
    return (
      <span className="glyph-wrap" data-morph="timer-icon">
        <Glyph name="timer" size={14} color={tint.orange} />
      </span>
    );
  return (
    <span className="glyph-wrap" data-morph="call-icon">
      <ProviderBadge id={snap.provider} size={16} />
    </span>
  );
}

/**
 * Click anywhere to jump there; drag to scrub. Hovering shows exactly where you'd land
 * (and, for video, a preview frame) before you commit.
 */
function Scrubber({
  position,
  length,
  onSeek,
  preview,
  hoverAt,
  label = "Playback position",
}: {
  position: number;
  length: number;
  onSeek: (fraction: number) => void;
  preview?: (fraction: number) => ReactNode;
  hoverAt?: number;
  label?: string;
}) {
  const [hover, setHover] = useState<number | null>(hoverAt ?? null);
  const [held, setHeld] = useState(false);
  const progress = Math.min(1, position / length);
  const shown = held && hover !== null ? hover : progress;
  const fractionAt = (element: HTMLElement, clientX: number) => {
    const box = element.getBoundingClientRect();
    return Math.max(0, Math.min(1, (clientX - box.left) / box.width));
  };
  const step = (seconds: number) => onSeek(Math.max(0, Math.min(1, (position + seconds) / length)));
  return (
    <div className="np-scrub fx" data-active={hover !== null} data-held={held}>
      <div
        className="np-track"
        role="slider"
        aria-label={label}
        aria-valuemin={0}
        aria-valuemax={length}
        aria-valuenow={Math.round(position)}
        aria-valuetext={fmt(position)}
        tabIndex={0}
        onKeyDown={(event) => {
          if (event.key === "ArrowRight") step(5);
          if (event.key === "ArrowLeft") step(-5);
        }}
        onPointerMove={(event) => setHover(fractionAt(event.currentTarget, event.clientX))}
        onPointerLeave={() => !held && setHover(hoverAt ?? null)}
        onPointerDown={(event) => {
          event.stopPropagation();
          const element = event.currentTarget;
          element.setPointerCapture(event.pointerId);
          setHeld(true);
          setHover(fractionAt(element, event.clientX));
          const move = (e: PointerEvent) => setHover(fractionAt(element, e.clientX));
          const up = (e: PointerEvent) => {
            element.removeEventListener("pointermove", move);
            element.removeEventListener("pointerup", up);
            element.removeEventListener("pointercancel", up);
            // Seek once, where you let go: a click is a jump, a drag is a scrub.
            onSeek(fractionAt(element, e.clientX));
            setHeld(false);
          };
          element.addEventListener("pointermove", move);
          element.addEventListener("pointerup", up);
          element.addEventListener("pointercancel", up);
        }}
      >
        <span className="np-bar">
          {hover !== null && <b style={{ width: `${hover * 100}%` }} />}
          <i style={{ width: `${shown * 100}%` }} />
        </span>
        <span className="np-knob" style={{ left: `${shown * 100}%` }} />
        {hover !== null && (
          <span
            className="np-bubble"
            style={{
              left: `clamp(${preview ? 60 : 24}px, ${hover * 100}%, calc(100% - ${preview ? 60 : 24}px))`,
            }}
          >
            {preview?.(hover)}
            <span className="num">{fmt(hover * length)}</span>
          </span>
        )}
      </div>
      <div className="np-times num">
        <span>{fmt(shown * length)}</span>
        <span>-{fmt(length - shown * length)}</span>
      </div>
    </div>
  );
}

function MusicPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const { track, playing } = snap;
  return (
    <div className="panel music-panel">
      <div className="np-head">
        <img
          className="np-art"
          data-morph="music-art"
          src={track.art}
          alt=""
          width={64}
          height={64}
        />
        {snap.lyrics ? (
          <div className="meta np-lyrics">
            <span>
              {track.title} · {track.artist}
            </span>
            <strong key={lyricAt(track.title, snap.position).index} className="np-line">
              {lyricAt(track.title, snap.position).line}
            </strong>
            <span className="np-next">{lyricAt(track.title, snap.position).next}</span>
          </div>
        ) : (
          <div className="meta fx" key={track.title}>
            <strong>{track.title}</strong>
            <span>{track.artist}</span>
            <span className="np-output">
              <Glyph name="airpods" size={11} />
              {snap.output}
            </span>
          </div>
        )}
        <button
          type="button"
          className="np-lyrics-toggle fx"
          aria-label={snap.lyrics ? "Hide lyrics" : "Show lyrics"}
          aria-pressed={!!snap.lyrics}
          onClick={actions.toggleLyrics}
        >
          <Glyph name="quote" size={13} />
        </button>
        <Waveform playing={playing} color="var(--art)" height={22} morph="music-wave" />
      </div>
      <Scrubber
        position={snap.position}
        length={track.length}
        onSeek={actions.seek}
        hoverAt={snap.seekPreview}
      />
      <div className="np-controls fx">
        <button
          type="button"
          className="np-side"
          aria-label={snap.liked ? "Unlike" : "Like"}
          aria-pressed={snap.liked}
          onClick={actions.toggleLike}
        >
          <span className="swap" key={snap.liked ? "on" : "off"}>
            <Glyph name={snap.liked ? "heartFill" : "heart"} size={19} />
          </span>
        </button>
        <button type="button" aria-label="Previous track" onClick={() => actions.skip(-1)}>
          <Glyph name="backward" size={26} />
        </button>
        <button
          type="button"
          className="np-play"
          aria-label={playing ? "Pause" : "Play"}
          onClick={actions.togglePlay}
        >
          <span className="swap" key={playing ? "pause" : "play"}>
            <Glyph name={playing ? "pause" : "play"} size={24} />
          </span>
        </button>
        <button type="button" aria-label="Next track" onClick={() => actions.skip(1)}>
          <Glyph name="forward" size={26} />
        </button>
        <button
          type="button"
          className="np-side"
          aria-label={`Output: ${snap.output}`}
          onClick={actions.toggleOutput}
        >
          <Glyph name="airplay" size={19} />
        </button>
      </div>
    </div>
  );
}

/** The frame pans with playback, so every point in the video looks different. */
const videoFrame = (fraction: number): CSSProperties => ({
  backgroundImage: `url(${VIDEO.still})`,
  backgroundPosition: `${fraction * 100}% 50%`,
});

/** The notch's video card resizes freely within these limits; the frame keeps its 2.6:1 shape. */
const VIDEO_MIN = 380;
const VIDEO_MAX = Math.min(760, Math.round(SCREEN_W * 0.6));
const VIDEO_STOPS = [440, 560, 680];
const videoCard = (w: number) => ({ w, h: Math.round(((w - 28) * 160) / 412) + 194 });

function VideoPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const { position, playing } = snap.video;
  return (
    <div className="panel video-panel">
      <ResizeEdges onResize={actions.resizeVideo} />
      <div
        className="vp-frame"
        data-morph="video-art"
        data-playing={playing}
        style={videoFrame(position / VIDEO.length)}
      >
        <span className="vp-badge fx">{VIDEO.source}</span>
      </div>
      <div className="vp-head fx">
        <div className="meta">
          <strong>{VIDEO.title}</strong>
          <span>{VIDEO.channel}</span>
        </div>
      </div>
      <Scrubber
        position={position}
        length={VIDEO.length}
        onSeek={actions.seekVideo}
        hoverAt={snap.seekPreview}
        label="Video position"
        preview={(fraction) => <span className="np-thumb" style={videoFrame(fraction)} />}
      />
      <div className="np-controls fx">
        <button type="button" className="np-side" aria-label="Captions">
          <Glyph name="captions" size={20} />
        </button>
        <button type="button" aria-label="Back 10 seconds" onClick={() => actions.skipVideo(-10)}>
          <Glyph name="back10" size={25} />
        </button>
        <button
          type="button"
          className="np-play"
          aria-label={playing ? "Pause" : "Play"}
          onClick={actions.toggleVideo}
        >
          <span className="swap" key={playing ? "pause" : "play"}>
            <Glyph name={playing ? "pause" : "play"} size={24} />
          </span>
        </button>
        <button type="button" aria-label="Forward 10 seconds" onClick={() => actions.skipVideo(10)}>
          <Glyph name="fwd10" size={25} />
        </button>
        <button
          type="button"
          className="np-side"
          aria-label="Pop out into a miniplayer"
          onClick={actions.popOut}
        >
          <Glyph name="pip" size={20} />
        </button>
      </div>
    </div>
  );
}

function TimerPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  return (
    <div className="panel row-panel">
      <div className="round-group fx">
        <button
          type="button"
          className="round orange"
          aria-label={snap.timerPaused ? "Resume timer" : "Pause timer"}
          onClick={actions.toggleTimer}
        >
          <span className="swap" key={snap.timerPaused ? "play" : "pause"}>
            <Glyph name={snap.timerPaused ? "play" : "pause"} size={20} />
          </span>
        </button>
        <button
          type="button"
          className="round gray"
          aria-label="Cancel timer"
          onClick={actions.cancelTimer}
        >
          <Glyph name="xmark" size={17} />
        </button>
      </div>
      <div className="timer-read">
        <span className="fx">Timer</span>
        <Digits
          value={fmt(Math.ceil(snap.timerLeft / 1000))}
          morph="timer-time"
          className="timer-big"
        />
      </div>
    </div>
  );
}

type Edge = "l" | "r" | "b" | "bl" | "br";

/** Every edge and bottom corner of a call resizes it. The card stays centred, so sides move in pairs. */
function ResizeEdges({ onResize }: { onResize: Actions["resizeCall"] }) {
  return (
    <>
      {(["l", "r", "b", "bl", "br"] as Edge[]).map((edge) => (
        <span
          key={edge}
          className="edge"
          data-edge={edge}
          aria-hidden="true"
          onPointerDown={(event) => onResize(event, edge)}
        />
      ))}
    </>
  );
}

/** Symmetric by construction: one face in the middle, equal company either side. */
function AvatarCluster({
  list,
  speaking,
  color,
}: {
  list: Person[];
  speaking: number;
  color: string;
}) {
  const center = list[0];
  const sides = list.slice(1, list.length >= 3 ? 3 : 2);
  const extra = list.length - 1 - sides.length;
  const face = (person: Person, index: number, size: number) => (
    <Avatar
      key={person.name}
      person={person}
      size={size}
      speaking={index === speaking}
      color={color}
    />
  );
  if (list.length === 2)
    return (
      <span className="cluster fx" data-count={2}>
        {face(list[0], 0, 46)}
        {face(list[1], 1, 46)}
      </span>
    );
  return (
    <span className="cluster fx" data-count={list.length}>
      {sides[0] && <span className="cluster-side">{face(sides[0], 1, 36)}</span>}
      <span className="cluster-center">
        {face(center, 0, 52)}
        {extra > 0 && <span className="cluster-more">+{extra}</span>}
      </span>
      {sides[1] && <span className="cluster-side">{face(sides[1], 2, 36)}</span>}
    </span>
  );
}

type CallLayout = "small" | "square" | "medium" | "wide" | "tall" | "large" | "theater";
const callLayouts: { id: CallLayout; name: string }[] = [
  { id: "small", name: "Row" },
  { id: "square", name: "Square" },
  { id: "medium", name: "Stage" },
  { id: "wide", name: "Wide" },
  { id: "tall", name: "Tall" },
  { id: "large", name: "Grid" },
  { id: "theater", name: "Theater" },
];
const callShape = (id: CallLayout) =>
  shapes[id === "medium" ? "expanded-call" : `expanded-call-${id}`];
/** The designed layout closest to a size you dragged to. */
function nearestCall(w: number, h: number): CallLayout {
  let best: CallLayout = "medium";
  let closest = Infinity;
  for (const { id } of callLayouts) {
    const [sw, sh] = callShape(id);
    const distance = ((w - sw) / 640) ** 2 + ((h - sh) / 440) ** 2;
    if (distance < closest) {
      closest = distance;
      best = id;
    }
  }
  return best;
}

function CallPanel({
  snap,
  actions,
  size = "medium",
}: {
  snap: Snapshot;
  actions: Actions;
  size?: "ringing" | CallLayout;
}) {
  const ringing = size === "ringing";
  const provider = providers[snap.provider];
  const group = provider.people.length > 1;
  const style = { "--provider": provider.color } as CSSProperties;
  if (ringing)
    return (
      <div className="panel row-panel call-ringing" style={style}>
        <div className="caller">
          <span className="caller-art fx" data-group={group}>
            <AvatarStack list={provider.people} size={group ? 38 : 46} max={group ? 2 : 1} />
            <span className="caller-badge" data-morph="call-icon">
              <ProviderBadge id={snap.provider} size={20} />
            </span>
          </span>
          <div className="meta">
            <span className="fx">{provider.kind}</span>
            <strong className="fx">{provider.title}</strong>
          </div>
        </div>
        <div className="round-group fx">
          <button
            type="button"
            className="round red"
            aria-label="Decline"
            onClick={actions.endCall}
          >
            <Glyph name="phoneDown" size={22} />
          </button>
          <button
            type="button"
            className="round green ringing"
            aria-label="Accept"
            onClick={actions.accept}
          >
            <Glyph name={provider.video ? "video" : "phone"} size={provider.video ? 22 : 20} />
          </button>
        </div>
      </div>
    );
  const timeText = fmt(snap.callSeconds);
  const controls = (
    <div className="call-controls fx">
      <button
        type="button"
        className={`round ${snap.muted ? "white" : "gray"}`}
        aria-label="Mute"
        aria-pressed={snap.muted}
        onClick={actions.toggleMute}
      >
        <span className="swap" key={snap.muted ? "off" : "on"}>
          <Glyph name={snap.muted ? "micOff" : "mic"} size={20} />
        </span>
      </button>
      {provider.video ? (
        <button
          type="button"
          className={`round ${snap.camera ? "gray" : "white"}`}
          aria-label="Camera"
          aria-pressed={snap.camera}
          onClick={actions.toggleCamera}
        >
          <span className="swap" key={snap.camera ? "on" : "off"}>
            <Glyph name={snap.camera ? "video" : "videoOff"} size={21} />
          </span>
        </button>
      ) : (
        <button type="button" className="round gray" aria-label="Speaker">
          <Glyph name="volume" size={21} />
        </button>
      )}
      <button
        type="button"
        className={`round ${snap.sharing ? "tinted" : "gray"}`}
        aria-label={provider.share ? "Share screen" : "Message"}
        aria-pressed={provider.share ? snap.sharing : undefined}
        onClick={provider.share ? actions.toggleShare : undefined}
      >
        <Glyph name={provider.share ? "share" : "message"} size={20} />
      </button>
      <button type="button" className="round red" aria-label="End call" onClick={actions.endCall}>
        <Glyph name="phoneDown" size={22} />
      </button>
    </div>
  );
  const grip = <ResizeEdges onResize={actions.resizeCall} />;
  const sub = (
    <span className="call-sub">
      <span className="glyph-wrap" data-morph="call-icon">
        <ProviderBadge id={snap.provider} size={14} />
      </span>
      <span className="fx">{provider.name}</span>
      <Digits value={timeText} morph="call-time" color={provider.color} />
    </span>
  );

  if (size === "small")
    return (
      <div className="panel row-panel call-small" style={style}>
        <div className="caller">
          <span className="fx">
            <AvatarStack
              list={provider.people}
              size={40}
              max={2}
              speaking={snap.speaking}
              color={provider.color}
            />
          </span>
          <div className="meta">
            <strong className="fx">{provider.title}</strong>
            {sub}
          </div>
        </div>
        <div className="round-group fx">
          <button
            type="button"
            className={`round ${snap.muted ? "white" : "gray"}`}
            aria-label="Mute"
            aria-pressed={snap.muted}
            onClick={actions.toggleMute}
          >
            <Glyph name={snap.muted ? "micOff" : "mic"} size={20} />
          </button>
          <button
            type="button"
            className="round red"
            aria-label="End call"
            onClick={actions.endCall}
          >
            <Glyph name="phoneDown" size={22} />
          </button>
        </div>
        {grip}
      </div>
    );

  if (size === "wide")
    return (
      <div className="panel row-panel call-wide" style={style}>
        <div className="caller">
          <span className="fx">
            <AvatarStack
              list={provider.people}
              size={46}
              max={3}
              speaking={snap.speaking}
              color={provider.color}
            />
          </span>
          <div className="meta">
            <strong className="fx">{provider.title}</strong>
            <span className="call-capsule fx">{sub}</span>
          </div>
        </div>
        {controls}
        {grip}
      </div>
    );

  if (size === "large" || size === "tall" || size === "theater") {
    const limit = size === "tall" ? 3 : 6;
    const tiles = group ? provider.people.slice(0, limit) : [provider.people[0]];
    return (
      <div className={`panel call-live call-large call-${size}`} style={style}>
        <div className="call-bar">
          <strong className="fx">{provider.title}</strong>
          {sub}
        </div>
        <div className="call-tiles fx" data-count={tiles.length + (group ? 0 : 1)}>
          {tiles.map((person, index) => (
            <div
              key={person.name}
              className="call-tile"
              data-speaking={index === snap.speaking}
              style={{ background: `linear-gradient(150deg, ${person.hue[0]}, ${person.hue[1]})` }}
            >
              <span className="tile-initials">{person.initials}</span>
              <span className="tile-name">{person.name.split(" ")[0]}</span>
            </div>
          ))}
          {!group && (
            <div className="call-tile tile-you" data-speaking={snap.speaking === -1 && !snap.muted}>
              <span className="tile-initials">You</span>
              <span className="tile-name">{snap.muted ? "Muted" : "You"}</span>
            </div>
          )}
        </div>
        {controls}
        {grip}
      </div>
    );
  }

  return (
    <div className={`panel call-live call-medium call-${size}`} style={style}>
      <div className="call-head">
        <AvatarCluster list={provider.people} speaking={snap.speaking} color={provider.color} />
        <strong className="fx">{provider.title}</strong>
        <span className="call-capsule fx">{sub}</span>
      </div>
      {controls}
      {grip}
    </div>
  );
}

function SendRing({ color, done, midway }: { color: string; done?: ReactNode; midway?: boolean }) {
  return (
    <span className="send-ring fx" style={{ "--send": color } as CSSProperties} aria-hidden="true">
      <svg viewBox="0 0 36 36" width="36" height="36">
        <circle
          cx="18"
          cy="18"
          r="15"
          fill="none"
          stroke="rgba(255,255,255,.16)"
          strokeWidth="3.4"
        />
        <circle
          className="send-progress"
          cx="18"
          cy="18"
          r="15"
          fill="none"
          stroke={color}
          strokeWidth="3.4"
          strokeLinecap="round"
          pathLength="100"
          transform="rotate(-90 18 18)"
        />
      </svg>
      <span className="send-count sending num">
        <CountUp to={midway ? 58 : 100} duration={1700} />
      </span>
      <span className="send-check">{done ?? <Glyph name="check" size={18} />}</span>
    </span>
  );
}

type Visual =
  | "pixels"
  | "squeeze"
  | "cutout"
  | "desk"
  | "page"
  | "merge"
  | "split"
  | "photos"
  | "sign"
  | "open"
  | "trim"
  | "lines"
  | "frames"
  | "link";

/** Every tool has its own picture of the work, its own result line and its own number. */
function toolLook(id: string, files: ShelfFile[]) {
  const n = files.length;
  const name = files[0]?.name.replace(/\.[^.]+$/, "") ?? "File";
  const looks: Record<string, { visual: Visual; motif: string; line: string; metric: string }> = {
    compress: { visual: "squeeze", motif: "squeeze", line: "12.4 MB → 4.0 MB", metric: "−68%" },
    archive: {
      visual: "squeeze",
      motif: "squeeze",
      line: `${n} files → ${name}.zip`,
      metric: "−41%",
    },
    upscale: { visual: "pixels", motif: "grid", line: "1024 × 576 → 4096 × 2304", metric: "4×" },
    removeBg: {
      visual: "cutout",
      motif: "checker",
      line: "Subject kept, background gone",
      metric: "PNG",
    },
    wallpaper: { visual: "desk", motif: "glow", line: "Filled on every display", metric: "Set" },
    toPdf: {
      visual: "page",
      motif: "ruled",
      line: `${n > 1 ? `${n} images` : name} → ${name}.pdf`,
      metric: `${n} pp`,
    },
    merge: {
      visual: "merge",
      motif: "ruled",
      line: `${n} PDFs → ${name} merged.pdf`,
      metric: `${n}→1`,
    },
    split: { visual: "split", motif: "ruled", line: `${name}.pdf → 6 files`, metric: "6 pp" },
    toImages: { visual: "photos", motif: "grid", line: "6 pages → PNG, 300 dpi", metric: "6" },
    sign: { visual: "sign", motif: "ruled", line: "Signed on page 4 · Maya Chen", metric: "p. 4" },
    extract: { visual: "open", motif: "glow", line: `${name}.zip → ${name}/`, metric: "24" },
    trim: { visual: "trim", motif: "wave", line: "3:12 → 0:30", metric: "0:30" },
    transcribe: { visual: "lines", motif: "ruled", line: `${name} → ${name}.txt`, metric: "412 w" },
    toGif: { visual: "frames", motif: "grid", line: "0:08 · 24 fps → 2.1 MB", metric: "GIF" },
    share: { visual: "link", motif: "glow", line: "isle.link/r8k2", metric: "Copied" },
  };
  return looks[id] ?? looks.share;
}

const pixelCache = new Map<string, string>();
/** A deliberately low-res copy, so Upscale has something visibly blocky to fix. */
function usePixelated(src?: string) {
  const [value, setValue] = useState(() => (src && pixelCache.get(src)) || "");
  useEffect(() => {
    if (!src) return;
    const cached = pixelCache.get(src);
    if (cached) return setValue(cached);
    let live = true;
    const image = new Image();
    image.crossOrigin = "anonymous";
    image.onload = () => {
      const tiny = document.createElement("canvas");
      tiny.width = 9;
      tiny.height = 9;
      const side = Math.min(image.naturalWidth, image.naturalHeight);
      tiny
        .getContext("2d")
        ?.drawImage(
          image,
          (image.naturalWidth - side) / 2,
          (image.naturalHeight - side) / 2,
          side,
          side,
          0,
          0,
          9,
          9,
        );
      const big = document.createElement("canvas");
      big.width = 92;
      big.height = 92;
      const context = big.getContext("2d");
      if (!context) return;
      context.imageSmoothingEnabled = false;
      context.drawImage(tiny, 0, 0, 92, 92);
      const url = big.toDataURL("image/png");
      pixelCache.set(src, url);
      if (live) setValue(url);
    };
    image.src = src;
    return () => {
      live = false;
    };
  }, [src]);
  return value;
}

function ToolVisual({ tool: run, files, kind }: { tool: Tool; files: ShelfFile[]; kind: Visual }) {
  const lead = files[0];
  const pixels = usePixelated(kind === "pixels" ? lead?.thumb : undefined);
  const content = lead?.thumb ? (
    <span className="tv-img" style={{ backgroundImage: `url(${lead.thumb})` }} />
  ) : (
    lead && <FileIcon file={lead} size={28} />
  );
  const page = <span className="tv-page" />;
  let body: ReactNode = content;
  if (kind === "pixels")
    body = (
      <>
        <span className="tv-img tv-blocky" style={{ backgroundImage: `url(${pixels})` }} />
        <span className="tv-reveal">{content}</span>
        <span className="tv-scan" />
      </>
    );
  if (kind === "squeeze")
    body = (
      <>
        <span className="tv-squeezed">{content}</span>
        <i className="tv-clamp" data-side="l" />
        <i className="tv-clamp" data-side="r" />
      </>
    );
  if (kind === "cutout")
    body = (
      <>
        <span className="tv-before">{content}</span>
        <span className="tv-reveal tv-cut">{content}</span>
        <span className="tv-scan" />
      </>
    );
  if (kind === "desk")
    body = (
      <span className="tv-screen">
        <span className="tv-bar" />
        <span className="tv-drop">{content}</span>
      </span>
    );
  if (kind === "page")
    body = (
      <>
        <span className="tv-before">{content}</span>
        <span className="tv-reveal tv-onpage">
          {page}
          <span className="tv-inset">{content}</span>
        </span>
      </>
    );
  if (kind === "merge" || kind === "split" || kind === "photos")
    body = [-1, 0, 1].map((side) => (
      <span
        key={side}
        className="tv-sheet"
        data-side={side}
        style={{ "--side": side } as CSSProperties}
      >
        {kind === "photos" && side !== 0 ? <span className="tv-photo" /> : page}
      </span>
    ));
  if (kind === "sign")
    body = (
      <>
        {page}
        <svg className="tv-ink" viewBox="0 0 40 20" aria-hidden="true">
          <path
            pathLength="100"
            d="M3 14c3-7 6-9 7-6s-3 8-1 7 5-9 7-8-1 7 1 7 4-6 6-6 0 5 2 5 4-3 6-4 3 1 6 0"
          />
        </svg>
      </>
    );
  if (kind === "open")
    body = (
      <>
        {[-1, 0, 1].map((side) => (
          <span key={side} className="tv-chip" style={{ "--side": side } as CSSProperties} />
        ))}
        <span className="tv-box">{content}</span>
      </>
    );
  if (kind === "trim")
    body = (
      <>
        <span className="tv-wave">
          {[5, 9, 14, 8, 12, 17, 10, 6, 13, 8, 4].map((height, index) => (
            <i key={index} style={{ height }} />
          ))}
        </span>
        <i className="tv-handle" data-side="l" />
        <i className="tv-handle" data-side="r" />
      </>
    );
  if (kind === "lines")
    body = (
      <span className="tv-lines">
        {[0.9, 0.7, 0.82, 0.5].map((width, index) => (
          <i key={index} style={{ "--w": width, "--i": index } as CSSProperties} />
        ))}
      </span>
    );
  if (kind === "frames")
    body = (
      <>
        {[0, 1, 2].map((index) => (
          <span key={index} className="tv-frame" style={{ "--i": index } as CSSProperties}>
            {content}
          </span>
        ))}
        <span className="tv-tag">GIF</span>
      </>
    );
  if (kind === "link")
    body = (
      <span className="tv-link">
        <Glyph name={run.glyph} size={20} />
      </span>
    );
  return (
    <span
      className="tv fx"
      data-visual={kind}
      data-image={!!lead?.thumb}
      style={{ "--tool": run.color } as CSSProperties}
      aria-hidden="true"
    >
      {body}
    </span>
  );
}

/** Counts up to the value once, like the battery level filling. */
function CountUp({ to, duration = 900 }: { to: number; duration?: number }) {
  const [value, setValue] = useState(0);
  useEffect(() => {
    let frame = 0;
    const start = performance.now();
    const tick = (now: number) => {
      const t = Math.min(1, (now - start) / duration);
      setValue(Math.round(to * (1 - (1 - t) ** 3)));
      if (t < 1) frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(frame);
  }, [to]);
  return <span className="num">{value}</span>;
}

function SendArt({ send }: { send: Send }) {
  return (
    <span
      className="send-art plate"
      data-via={send.via}
      style={{ "--send": sendTargets[send.via].color } as CSSProperties}
      aria-hidden="true"
    >
      <span className="send-files" data-many={send.files.length > 1}>
        {send.files.slice(0, 2).map((file) => (
          <span key={file.id}>
            <FileIcon file={file} size={send.files.length > 1 ? 30 : 34} />
          </span>
        ))}
      </span>
      <span className="send-to">
        {send.via === "whatsapp" || send.via === "messages" ? (
          <Avatar person={people.maya} size={22} />
        ) : (
          <Glyph name={sendTargets[send.via].glyph} size={13} />
        )}
      </span>
    </span>
  );
}

function AlertContent({ id, snap }: { id: AlertId; snap: Snapshot }) {
  if (id === "tool" && snap.toolRun) {
    const { tool: run, files } = snap.toolRun;
    const look = toolLook(run.id, files);
    return (
      <div
        className="panel row-panel tool-card"
        role="status"
        data-tool={run.id}
        data-motif={look.motif}
        style={{ "--tool": run.color } as CSSProperties}
      >
        <div className="caller fx">
          <ToolVisual tool={run} files={files} kind={look.visual} />
          <div className="meta">
            <strong>{run.label}</strong>
            <span className="send-label">
              <span className="sending">Working on {filesLabel(files)}…</span>
              <span className="sent tool-line">{look.line}</span>
            </span>
          </div>
        </div>
        <span className="tool-metric fx" aria-hidden="true">
          <span className="sending tm-work">
            <CountUp to={snap.midway ? 58 : 100} duration={1700} />%
          </span>
          <span className="sent tm-done">{look.metric}</span>
        </span>
        <span className="tool-progress" aria-hidden="true" />
      </div>
    );
  }
  if (id === "airdrop" && snap.send) {
    const target = sendTargets[snap.send.via];
    return (
      <div
        className="panel row-panel send-card"
        role="status"
        data-via={snap.send.via}
        style={{ "--send": target.color } as CSSProperties}
      >
        <div className="caller fx">
          <SendArt send={snap.send} />
          <div className="meta">
            <strong>{filesLabel(snap.send.files)}</strong>
            <span className="send-label">
              <span className="sending">Sending to {target.to}…</span>
              <span className="sent">{target.sent}</span>
            </span>
          </div>
        </div>
        <SendRing
          color={target.color}
          midway={snap.midway}
          done={
            snap.send.via === "whatsapp" || snap.send.via === "messages" ? (
              <Avatar person={people.maya} size={42} />
            ) : (
              <Glyph name={sendTargets[snap.send.via].glyph} size={20} />
            )
          }
        />
      </div>
    );
  }
  if (id === "callEnded" && snap.ended) {
    const ended = snap.ended;
    return (
      <div
        className="compact call-ended"
        role="status"
        aria-label={`${ended.declined ? "Declined" : "Call ended"}, ${fmt(ended.seconds)}`}
      >
        <span className="lead">
          <span className="glyph-wrap" data-morph="call-icon">
            <ProviderBadge id={ended.provider} size={17} />
          </span>
          <span className="alert-text fx">{ended.declined ? "Declined" : "Call ended"}</span>
        </span>
        <span className="trail">
          <Digits value={fmt(ended.seconds)} morph="call-time" color={tint.red} />
        </span>
      </div>
    );
  }
  const pill = (label: string, lead: ReactNode, text: ReactNode, trail: ReactNode) => (
    <div className="compact status-pill" role="status" aria-label={label}>
      <span className="lead">
        {lead}
        <span className="alert-text fx">{text}</span>
      </span>
      <span className="trail fx">{trail}</span>
    </div>
  );
  if (id === "toast" && snap.toast)
    return pill(
      `${snap.toast.text}, ${snap.toast.detail}`,
      <span className="glyph-wrap" style={{ color: snap.toast.color }}>
        <Glyph name={snap.toast.glyph} size={15} />
      </span>,
      snap.toast.text,
      <span className="pill-dim pill-snippet">{snap.toast.detail}</span>,
    );
  if (id === "replySent" && snap.replyTo)
    return pill(
      `Replied to ${snap.replyTo.from}`,
      <AppBadge app={snap.replyTo.app} size={17} morph="note-icon" />,
      "Replied",
      <span className="pill-dim">{snap.replyTo.from.split(" ")[0]}</span>,
    );
  if (id === "copied" && snap.copied)
    return pill(
      "Copied",
      <span className="glyph-wrap" data-morph="clip-icon">
        <Glyph name="clipboard" size={15} />
      </span>,
      "Copied",
      <span className="pill-dim pill-snippet">{clipLabel(snap.copied)}</span>,
    );
  if (id === "screenshot" && snap.clips[0]?.kind === "image")
    return pill(
      "Screenshot copied to the clipboard",
      <span className="pill-shot" data-morph="clip-shot" style={clipImage(snap.clips[0])} />,
      "Screenshot",
      <span className="pill-dim">In Clipboard</span>,
    );
  if (id === "downloaded" && snap.lastDownload) {
    const file = {
      id: "dl",
      name: snap.lastDownload.name,
      kind: snap.lastDownload.kind,
      x: 0,
      y: 0,
    };
    return pill(
      `${file.name} downloaded, on the Shelf`,
      <span className="glyph-wrap" data-morph="dl-ring">
        <FileIcon file={file} size={18} />
      </span>,
      "Downloaded",
      <span className="pill-dim">On Shelf</span>,
    );
  }
  if (id === "charging")
    return (
      <div className="compact charge" role="status" aria-label="Charging, 82 percent">
        <span className="lead fx">
          <span className="charge-bolt">
            <Glyph name="bolt" size={12} />
          </span>
          <span className="alert-text">Charging</span>
        </span>
        <span className="trail fx">
          <span className="alert-text charge-level">
            <CountUp to={82} />%
          </span>
          <BatteryCharging />
        </span>
      </div>
    );
  if (id === "airpods")
    return (
      <div className="panel row-panel" role="status">
        <div className="caller fx">
          <span className="plate">
            <Glyph name="airpods" size={28} />
          </span>
          <div className="meta">
            <strong>AirPods Pro</strong>
            <span>Connected</span>
          </div>
        </div>
        <span className="fx pop">
          <Ring value={92} color={tint.green} label="92" />
        </span>
      </div>
    );
  const parts: Record<Extract<AlertId, "focus" | "timerDone">, [ReactNode, ReactNode, string]> = {
    focus: [
      <>
        <Glyph name="moon" size={14} color={snap.focusOn ? tint.indigo : "#8e8e93"} />
        <span className="alert-text">Focus</span>
      </>,
      <span className="alert-text" style={{ color: snap.focusOn ? tint.indigo : "#8e8e93" }}>
        {snap.focusOn ? "On" : "Off"}
      </span>,
      `Focus ${snap.focusOn ? "on" : "off"}`,
    ],
    timerDone: [
      <span className="glyph-wrap" data-morph="timer-icon">
        <Glyph name="timer" size={16} color={tint.orange} />
      </span>,
      <span className="alert-text" style={{ color: tint.orange }}>
        Done
      </span>,
      "Timer done",
    ],
  };
  if (id !== "focus" && id !== "timerDone") return null;
  const [lead, trail, label] = parts[id];
  return (
    <div className="compact" role="status" aria-label={label}>
      <span className="lead fx">{lead}</span>
      <span className="trail fx">{trail}</span>
    </div>
  );
}

type AmbientSpec = {
  /** wash: soft colour field. fill: a level that drains or fills. beam: a sweep while working. */
  mode: "wash" | "fill" | "beam";
  a: string;
  b?: string;
  image?: string;
  level?: number;
  blobs?: string[];
  muted?: boolean;
};

const kindColor = (file: ShelfFile) => fileStyle[file.kind][0];

/** Every card borrows colour from whatever it is showing. Compact pills stay pure black hardware. */
function ambientFor(view: View, snap: Snapshot): AmbientSpec | null {
  if (view.kind === "expanded") {
    if (view.id === "music") return { mode: "wash", a: "var(--art)", image: snap.track.art };
    if (view.id === "video") return { mode: "wash", a: "var(--vid)", image: VIDEO.still };
    if (view.id === "session" && snap.session)
      return {
        mode: "fill",
        a: sessionModes[snap.session.mode].color,
        level: snap.session.left / snap.session.length,
        muted: snap.session.paused,
      };
    if (view.id === "timer")
      return {
        mode: "fill",
        a: tint.orange,
        level: Math.min(1, snap.timerLeft / (snap.timerTotal ?? TIMER_MS)),
        muted: snap.timerPaused,
      };
    // The Shelf has its own look (a glass ledge), not a colour wash.
    if (view.id === "shelf") return null;
    const provider = providers[snap.provider];
    return { mode: "wash", a: provider.color, b: provider.people[0].hue[1] };
  }
  if (view.kind !== "alert") return null;
  if (view.id === "charging") return { mode: "fill", a: tint.green, level: 0.82 };
  if (view.id === "focus") return { mode: "wash", a: snap.focusOn ? tint.indigo : "#8e8e93" };
  if (view.id === "timerDone") return { mode: "wash", a: tint.orange };
  if (view.id === "airpods") return { mode: "wash", a: "#c7d3e6", b: tint.green };
  return null;
}

/** Pre-blurred artwork that cross-fades when it changes, instead of blinking to black. */
function AmbientImage({ src }: { src?: string }) {
  const blurred = useBlurred(src);
  const [layers, setLayers] = useState<string[]>(() => (blurred ? [blurred] : []));
  useEffect(() => {
    if (!blurred) return;
    setLayers((list) => (list.at(-1) === blurred ? list : [...list.slice(-1), blurred]));
    const settle = window.setTimeout(() => setLayers((list) => list.slice(-1)), 900);
    return () => window.clearTimeout(settle);
  }, [blurred]);
  return (
    <>
      {layers.map((layer, index) => (
        <span
          key={layer.slice(-24)}
          className="amb-img"
          data-leaving={index < layers.length - 1}
          style={{ backgroundImage: `url(${layer})` }}
        />
      ))}
    </>
  );
}

function Ambient({ spec }: { spec: AmbientSpec }) {
  return (
    <span
      className="ambient"
      data-mode={spec.mode}
      data-muted={spec.muted}
      style={
        {
          "--a1": spec.a,
          "--a2": spec.b ?? spec.a,
          "--level": spec.level ?? 1,
        } as CSSProperties
      }
      aria-hidden="true"
    >
      <AmbientImage src={spec.image} />
      {spec.blobs?.map((color, index) => (
        <i key={index} style={{ "--c": color, "--i": index } as CSSProperties} />
      ))}
      {spec.mode === "fill" && <b />}
    </span>
  );
}

function AppBadge({ app, size = 18, morph }: { app: NoteApp; size?: number; morph?: string }) {
  const info = noteApps[app];
  return (
    <span
      className="app-badge"
      data-morph={morph}
      style={{ width: size, height: size, borderRadius: size * 0.3, background: info.color }}
      aria-hidden="true"
    >
      <Glyph name={info.glyph} size={Math.round(size * 0.62)} color="#fff" />
    </span>
  );
}

const shareOptions: (Via | "link")[] = [
  "airdrop",
  "messages",
  "mail",
  "whatsapp",
  "discord",
  "link",
];

/** Share opens a sheet in the island: pick where it goes, then it flies there. */
function SharePanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const files = snap.shareFiles;
  return (
    <div className="panel share-panel">
      <div className="share-head fx">
        <span className="share-file">
          {files[0] && <FileIcon file={files[0]} size={20} />}
          <strong>Share {filesLabel(files)}</strong>
        </span>
        <button type="button" className="pill-button" onClick={actions.closeShare}>
          Cancel
        </button>
      </div>
      <div className="share-targets">
        {shareOptions.map((option, index) => {
          const target = option === "link" ? null : sendTargets[option];
          return (
            <button
              key={option}
              type="button"
              className="share-target"
              style={{ "--i": index, "--c": target?.color ?? "#8e8e93" } as CSSProperties}
              onClick={() => actions.shareTo(option)}
            >
              <span className="share-icon">
                <Glyph name={target?.glyph ?? "link"} size={22} color="#fff" />
              </span>
              <span>{target?.label ?? "Copy link"}</span>
            </button>
          );
        })}
      </div>
    </div>
  );
}

function ReplyBox({ note, actions }: { note: Note; actions: Actions }) {
  const [text, setText] = useState("");
  const field = useRef<HTMLInputElement>(null);
  useEffect(() => {
    field.current?.focus({ preventScroll: true });
  }, []);
  return (
    <div className="note-compose fx">
      {note.replies && (
        <div className="quick-replies">
          {note.replies.map((reply) => (
            <button
              key={reply}
              type="button"
              className="quick-reply"
              onClick={() => actions.sendReply(reply)}
            >
              {reply}
            </button>
          ))}
        </div>
      )}
      <form
        className="reply-field"
        onSubmit={(event) => {
          event.preventDefault();
          if (text.trim()) actions.sendReply(text.trim());
        }}
      >
        <input
          ref={field}
          value={text}
          onChange={(event) => setText(event.target.value)}
          onKeyDown={(event) => event.key === "Escape" && actions.cancelReply()}
          placeholder={`Reply to ${note.from.split(" ")[0]}`}
          aria-label={`Reply to ${note.from}`}
        />
        <button type="submit" className="reply-send" aria-label="Send" disabled={!text.trim()}>
          <Glyph name="send" size={15} />
        </button>
      </form>
    </div>
  );
}

function NotePanel({
  snap,
  actions,
  replying,
}: {
  snap: Snapshot;
  actions: Actions;
  replying?: boolean;
}) {
  const note = snap.notes[0];
  if (!note) return null;
  const app = noteApps[note.app];
  const more = snap.notes.length - 1;
  return (
    <div
      className="panel note-panel"
      data-app={note.app}
      style={{ "--app": app.color } as CSSProperties}
    >
      <div className="note-row">
        <span className="note-art fx">
          {note.person ? (
            <Avatar person={note.person} size={46} />
          ) : (
            <span className="plate note-agent">
              <Glyph name={app.glyph} size={24} color={app.color} />
            </span>
          )}
          {note.person && <AppBadge app={note.app} size={18} morph="note-icon" />}
        </span>
        <div className="note-body fx">
          <div className="note-top">
            <strong>{note.from}</strong>
            <span>{note.title ?? app.name}</span>
            <time>{note.time}</time>
          </div>
          <p>{note.text}</p>
        </div>
        {!replying && (
          <button
            type="button"
            className="round gray note-action fx"
            aria-label={`Reply to ${note.from}`}
            onClick={actions.replyNote}
          >
            <Glyph name="reply" size={18} />
          </button>
        )}
      </div>
      {more > 0 && !replying && (
        <button type="button" className="note-more fx" onClick={actions.dismissNote}>
          +{more} more
        </button>
      )}
      {replying && <ReplyBox note={note} actions={actions} />}
    </div>
  );
}

const clipLabel = (clip: Clip) =>
  clip.kind === "image" ? "Screenshot" : clip.value.replace(/^https?:\/\//, "");
const clipImage = (clip: Clip): CSSProperties => ({
  backgroundImage: `url(${clip.value})`,
  backgroundPosition: clip.pos ?? "center",
  backgroundSize: clip.pos ? "520% auto" : "cover",
});

/** Everything you copied, screenshots included. Click to copy again, x to forget it. */
function ClipPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const clips = snap.clips.slice(0, 5);
  return (
    <div className="panel clip-panel">
      <div className="clip-head fx">
        <span className="clip-title">
          <span className="glyph-wrap" data-morph="clip-icon">
            <Glyph name="clipboard" size={15} />
          </span>
          Clipboard <b className="num">{snap.clips.length}</b>
        </span>
        <span className="clip-hint">Click to copy · ⌘⇧V</span>
        <button
          type="button"
          className="pill-button"
          onClick={actions.clearClips}
          disabled={!snap.clips.length}
        >
          Clear
        </button>
      </div>
      <div className="clip-strip">
        {clips.map((clip, index) => (
          <div
            className="clip"
            key={clip.id}
            data-kind={clip.kind}
            style={{ "--i": index } as CSSProperties}
          >
            <button
              type="button"
              className="clip-body"
              aria-label={`Copy ${clipLabel(clip)}`}
              onClick={() => actions.copyClip(clip.id)}
            >
              {clip.kind === "image" && (
                <span
                  className="clip-image"
                  data-morph={index === 0 ? "clip-shot" : undefined}
                  style={clipImage(clip)}
                />
              )}
              {clip.kind === "color" && (
                <span className="clip-color" style={{ background: clip.value }}>
                  <code>{clip.value.toUpperCase()}</code>
                </span>
              )}
              {clip.kind === "link" && (
                <span className="clip-link">
                  <span className="clip-favicon">{clipLabel(clip)[0].toUpperCase()}</span>
                  <span>{clipLabel(clip)}</span>
                </span>
              )}
              {(clip.kind === "text" || clip.kind === "code") && (
                <span className="clip-text">{clip.value}</span>
              )}
            </button>
            <span className="clip-meta">
              <span>{clip.source}</span>
              <time>{clip.time}</time>
            </span>
            <span className="clip-tools">
              {clip.kind === "image" && (
                <button
                  type="button"
                  aria-label="Open in Orbit"
                  onClick={() => actions.clipToOrbit(clip.id)}
                >
                  <Glyph name="orbitGlyph" size={11} />
                </button>
              )}
              <button type="button" aria-label="Delete" onClick={() => actions.deleteClip(clip.id)}>
                <Glyph name="xmark" size={8} />
              </button>
            </span>
          </div>
        ))}
        {!snap.clips.length && (
          <p className="clip-empty">Nothing copied yet. Copy anything, it lands here.</p>
        )}
      </div>
    </div>
  );
}

function StackPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const { tab, tasks, ideas } = snap.stack;
  const [text, setText] = useState("");
  const open = tasks.filter((task) => !task.done).length;
  const tabs: [StackTab, string, number | null][] = [
    ["tasks", "Tasks", open],
    ["ideas", "Ideas", ideas.length],
    ["focus", "Focus", null],
  ];
  return (
    <div className="panel stack-panel">
      <div className="stack-tabs fx" role="tablist">
        {tabs.map(([id, label, count]) => (
          <button
            key={id}
            type="button"
            role="tab"
            aria-selected={tab === id}
            className="stack-tab"
            onClick={() => actions.stackTab(id)}
          >
            {label}
            {count !== null && <b className="num">{count}</b>}
          </button>
        ))}
      </div>
      <div className="stack-body" key={tab}>
        {tab === "tasks" && (
          <ul className="stack-list">
            {tasks.slice(0, 5).map((task) => (
              <li key={task.id} data-done={task.done}>
                <button
                  type="button"
                  className="stack-check"
                  aria-label={task.done ? `Mark ${task.text} not done` : `Complete ${task.text}`}
                  aria-pressed={task.done}
                  onClick={() => actions.toggleTask(task.id)}
                >
                  {task.done && <Glyph name="check" size={11} />}
                </button>
                <span>{task.text}</span>
                {task.tag && <em>{task.tag}</em>}
              </li>
            ))}
          </ul>
        )}
        {tab === "ideas" && (
          <div className="stack-ideas">
            {ideas.slice(0, 6).map((idea, index) => (
              <span key={idea.id} className="idea" style={{ "--i": index } as CSSProperties}>
                {idea.text}
                <button
                  type="button"
                  aria-label="Remove idea"
                  onClick={() => actions.removeIdea(idea.id)}
                >
                  <Glyph name="xmark" size={7} />
                </button>
              </span>
            ))}
          </div>
        )}
        {tab === "focus" && (
          <div className="stack-modes">
            {(Object.keys(sessionModes) as SessionMode[]).map((mode) => {
              const info = sessionModes[mode];
              return (
                <button
                  key={mode}
                  type="button"
                  className="mode"
                  style={{ "--c": info.color } as CSSProperties}
                  onClick={() => actions.startSession(mode)}
                >
                  <strong className="num">{info.minutes}</strong>
                  <span>min</span>
                  <b>{info.label}</b>
                  <small>{info.note}</small>
                </button>
              );
            })}
          </div>
        )}
      </div>
      {tab !== "focus" && (
        <form
          className="reply-field stack-add fx"
          onSubmit={(event) => {
            event.preventDefault();
            if (!text.trim()) return;
            actions.addItem(text.trim());
            setText("");
          }}
        >
          <input
            value={text}
            onChange={(event) => setText(event.target.value)}
            placeholder={tab === "tasks" ? "Add a task" : "Catch an idea"}
            aria-label={tab === "tasks" ? "Add a task" : "Add an idea"}
          />
          <button type="submit" className="reply-send" aria-label="Add" disabled={!text.trim()}>
            <Glyph name="send" size={15} />
          </button>
        </form>
      )}
    </div>
  );
}

function SessionPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const session = snap.session;
  if (!session) return null;
  const info = sessionModes[session.mode];
  return (
    <div className="panel row-panel session-panel" style={{ "--c": info.color } as CSSProperties}>
      <div className="round-group fx">
        <button
          type="button"
          className="round session-toggle"
          aria-label={session.paused ? "Resume" : "Pause"}
          onClick={actions.toggleSession}
        >
          <span className="swap" key={session.paused ? "play" : "pause"}>
            <Glyph name={session.paused ? "play" : "pause"} size={20} />
          </span>
        </button>
        <button
          type="button"
          className="round gray"
          aria-label="End session"
          onClick={actions.stopSession}
        >
          <Glyph name="xmark" size={17} />
        </button>
      </div>
      <div className="timer-read session-read">
        <span className="fx">
          {info.label}
          {session.held > 0 && ` · ${session.held} held`}
        </span>
        <Digits
          value={fmt(Math.ceil(session.left / 1000))}
          morph="session-time"
          className="timer-big"
        />
      </div>
    </div>
  );
}

function HudPill({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const hud = snap.hud;
  if (!hud) return null;
  const info = huds[hud.kind];
  const glyph = hud.kind === "volume" && hud.level === 0 ? "speakerOff" : info.glyph;
  const setFrom = (element: HTMLElement, clientX: number) => {
    const box = element.getBoundingClientRect();
    actions.setLevel(hud.kind, Math.max(0, Math.min(1, (clientX - box.left) / box.width)));
  };
  return (
    <div
      className="compact hud"
      onWheel={(event) =>
        actions.setLevel(hud.kind, Math.max(0, Math.min(1, hud.level - event.deltaY / 600)))
      }
    >
      <span className="lead">
        <span className="glyph-wrap hud-glyph" key={glyph}>
          <Glyph name={glyph} size={15} />
        </span>
      </span>
      <span className="trail">
        <span
          className="hud-bar"
          role="slider"
          aria-label={info.label}
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={Math.round(hud.level * 100)}
          tabIndex={0}
          onKeyDown={(event) => {
            if (event.key === "ArrowRight" || event.key === "ArrowUp")
              actions.setLevel(hud.kind, Math.min(1, hud.level + 0.0625));
            if (event.key === "ArrowLeft" || event.key === "ArrowDown")
              actions.setLevel(hud.kind, Math.max(0, hud.level - 0.0625));
          }}
          onPointerDown={(event) => {
            event.stopPropagation();
            const element = event.currentTarget;
            element.setPointerCapture(event.pointerId);
            setFrom(element, event.clientX);
            const move = (e: PointerEvent) => setFrom(element, e.clientX);
            const up = () => {
              element.removeEventListener("pointermove", move);
              element.removeEventListener("pointerup", up);
            };
            element.addEventListener("pointermove", move);
            element.addEventListener("pointerup", up);
          }}
        >
          <i style={{ width: `${hud.level * 100}%` }} />
        </span>
      </span>
    </div>
  );
}

function BatteriesPanel() {
  return (
    <div className="panel batteries-panel">
      {devices.map((device, index) => {
        const color = device.level <= 20 ? tint.red : device.charging ? tint.green : "#ffffff";
        return (
          <div
            key={device.name}
            className="battery-cell fx"
            style={{ "--i": index } as CSSProperties}
          >
            <span className="battery-ring device-ring">
              <svg viewBox="0 0 36 36" aria-hidden="true">
                <circle
                  cx="18"
                  cy="18"
                  r="15"
                  fill="none"
                  stroke="rgba(255,255,255,.14)"
                  strokeWidth="3"
                />
                <circle
                  className="battery-ring-fill"
                  cx="18"
                  cy="18"
                  r="15"
                  fill="none"
                  stroke={color}
                  strokeWidth="3"
                  strokeLinecap="round"
                  pathLength="100"
                  strokeDasharray={`${device.level} 100`}
                  transform="rotate(-90 18 18)"
                />
              </svg>
              <span className="device-glyph">
                <Glyph name={device.glyph} size={18} />
              </span>
              {device.charging && (
                <span className="device-bolt">
                  <Glyph name="bolt" size={9} />
                </span>
              )}
            </span>
            <strong className="num" style={{ color: device.level <= 20 ? tint.red : undefined }}>
              {device.level}%
            </strong>
            <span>{device.name}</span>
          </div>
        );
      })}
    </div>
  );
}

function CommandPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const [text, setText] = useState(snap.commandDraft ?? "");
  const field = useRef<HTMLInputElement>(null);
  useEffect(() => {
    field.current?.focus({ preventScroll: true });
  }, []);
  const result = parseCommand(text);
  return (
    <div className="panel command-panel">
      <form
        className="command-field fx"
        onSubmit={(event) => {
          event.preventDefault();
          if (result.kind !== "none") actions.runCommand(text);
        }}
      >
        <Glyph name="search" size={15} />
        <input
          ref={field}
          value={text}
          onChange={(event) => setText(event.target.value)}
          placeholder="Calculate, convert, timer 25, task …"
          aria-label="Command"
        />
        <kbd>esc</kbd>
      </form>
      <div
        className="command-result fx"
        data-kind={result.kind}
        key={result.kind}
        style={{ "--c": result.color } as CSSProperties}
      >
        <span className="command-icon">
          <Glyph name={result.glyph} size={15} />
        </span>
        <strong>{result.title}</strong>
        {result.detail && <span>{result.detail}</span>}
      </div>
    </div>
  );
}

function PrivacyPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const privacy = snap.privacy;
  if (!privacy) return null;
  const app = providers[privacy.app].name;
  const using = [privacy.camera && "camera", privacy.mic && "mic"].filter(Boolean).join(" and ");
  return (
    <div className="panel row-panel privacy-panel">
      <div className="caller fx">
        <span className="plate">
          <ProviderBadge id={privacy.app} size={28} />
        </span>
        <div className="meta">
          <strong>{using ? `${app} is using your ${using}` : `${app} has no access`}</strong>
          <span>Tap to cut it off instantly</span>
        </div>
      </div>
      <div className="round-group fx">
        <button
          type="button"
          className={`round ${privacy.camera ? "privacy-cam" : "gray"}`}
          aria-label={privacy.camera ? "Turn off camera" : "Camera is off"}
          aria-pressed={!privacy.camera}
          onClick={() => actions.togglePrivacy("camera")}
        >
          <Glyph name={privacy.camera ? "video" : "videoOff"} size={19} />
        </button>
        <button
          type="button"
          className={`round ${privacy.mic ? "privacy-mic" : "gray"}`}
          aria-label={privacy.mic ? "Turn off microphone" : "Microphone is off"}
          aria-pressed={!privacy.mic}
          onClick={() => actions.togglePrivacy("mic")}
        >
          <Glyph name={privacy.mic ? "mic" : "micOff"} size={19} />
        </button>
      </div>
    </div>
  );
}

function RecordPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const record = snap.record;
  if (!record) return null;
  return (
    <div className="panel row-panel record-panel">
      <div className="round-group fx">
        <button
          type="button"
          className="round red"
          aria-label="Stop recording"
          onClick={actions.stopRecord}
        >
          <Glyph name="stop" size={17} />
        </button>
        <button
          type="button"
          className="round gray"
          aria-label={record.paused ? "Resume recording" : "Pause recording"}
          onClick={actions.toggleRecord}
        >
          <span className="swap" key={record.paused ? "play" : "pause"}>
            <Glyph name={record.paused ? "play" : "pause"} size={18} />
          </span>
        </button>
      </div>
      <div className="timer-read record-read">
        <span className="fx">{record.paused ? "Paused" : "Recording · Full screen"}</span>
        <Digits value={fmt(record.seconds)} morph="record-time" className="timer-big" />
      </div>
    </div>
  );
}

function ProgressRing({
  value,
  size = 16,
  color = tint.blue,
  morph,
}: {
  value: number;
  size?: number;
  color?: string;
  morph?: string;
}) {
  return (
    <span className="glyph-wrap" data-morph={morph}>
      <svg width={size} height={size} viewBox="0 0 20 20" aria-hidden="true">
        <circle cx="10" cy="10" r="8" fill="none" stroke="rgba(255,255,255,.18)" strokeWidth="3" />
        <circle
          cx="10"
          cy="10"
          r="8"
          fill="none"
          stroke={color}
          strokeWidth="3"
          strokeLinecap="round"
          pathLength="100"
          strokeDasharray={`${value * 100} 100`}
          transform="rotate(-90 10 10)"
          style={{ transition: "stroke-dasharray .3s linear" }}
        />
      </svg>
    </span>
  );
}

const mb = (value: number) =>
  value >= 1000 ? `${(value / 1000).toFixed(1)} GB` : `${Math.round(value)} MB`;

function DownloadPanel({ snap, actions }: { snap: Snapshot; actions: Actions }) {
  const list = snap.downloads.slice(0, 3);
  return (
    <div className="panel download-panel">
      <div className="dl-head fx">
        <span>
          <ProgressRing
            value={list.reduce((sum, item) => sum + item.progress, 0) / Math.max(1, list.length)}
            size={15}
            morph="dl-ring"
          />
          Downloads
        </span>
        <span className="pill-dim">Lands on the Shelf when done</span>
      </div>
      <div className="dl-list">
        {list.map((item) => {
          const left = ((1 - item.progress) * item.size) / (item.size / 14);
          return (
            <div className="dl-row fx" key={item.id} data-paused={item.paused}>
              <FileIcon
                file={{ id: item.id, name: item.name, kind: item.kind, x: 0, y: 0 }}
                size={30}
              />
              <div className="dl-info">
                <strong>{item.name}</strong>
                <span className="dl-bar">
                  <i style={{ width: `${item.progress * 100}%` }} />
                </span>
                <span className="dl-meta num">
                  {mb(item.progress * item.size)} of {mb(item.size)} ·{" "}
                  {item.paused ? "Paused" : `${mb(item.size / 14)}/s · ${Math.ceil(left)} s left`}
                </span>
              </div>
              <button
                type="button"
                className="round gray dl-button"
                aria-label={item.paused ? "Resume" : "Pause"}
                onClick={() => actions.toggleDownload(item.id)}
              >
                <Glyph name={item.paused ? "play" : "pause"} size={13} />
              </button>
              <button
                type="button"
                className="round gray dl-button"
                aria-label="Cancel download"
                onClick={() => actions.cancelDownload(item.id)}
              >
                <Glyph name="xmark" size={11} />
              </button>
            </div>
          );
        })}
      </div>
    </div>
  );
}

function IslandContent({ view, snap, actions }: { view: View; snap: Snapshot; actions: Actions }) {
  const ambient = ambientFor(view, snap);
  return (
    <>
      {ambient && <Ambient spec={ambient} />}
      <ViewContent view={view} snap={snap} actions={actions} />
    </>
  );
}

function ViewContent({ view, snap, actions }: { view: View; snap: Snapshot; actions: Actions }) {
  if (view.kind === "idle") return null;
  if (view.kind === "drop") return <Orbit view={view} actions={actions} />;
  if (view.kind === "share") return <SharePanel snap={snap} actions={actions} />;
  if (view.kind === "notify")
    return <NotePanel snap={snap} actions={actions} replying={view.replying} />;
  if (view.kind === "clipboard") return <ClipPanel snap={snap} actions={actions} />;
  if (view.kind === "stack") return <StackPanel snap={snap} actions={actions} />;
  if (view.kind === "hud") return <HudPill snap={snap} actions={actions} />;
  if (view.kind === "batteries") return <BatteriesPanel />;
  if (view.kind === "command") return <CommandPanel snap={snap} actions={actions} />;
  if (view.kind === "alert") return <AlertContent id={view.id} snap={snap} />;
  if (view.kind === "compact") {
    const { label, lead, trail } = compactParts(view.id, snap);
    return (
      <button
        type="button"
        className="compact"
        aria-label={`${label}. Expand`}
        onClick={() => actions.expand(view.id)}
        onPointerDown={view.id === "shelf" ? (event) => actions.pullShelf(event) : undefined}
      >
        <span className="lead">{lead}</span>
        <span className="trail">{trail}</span>
      </button>
    );
  }
  if (view.id === "music") return <MusicPanel snap={snap} actions={actions} />;
  if (view.id === "timer") return <TimerPanel snap={snap} actions={actions} />;
  if (view.id === "shelf") return <ShelfPanel snap={snap} actions={actions} />;
  if (view.id === "video") return <VideoPanel snap={snap} actions={actions} />;
  if (view.id === "download") return <DownloadPanel snap={snap} actions={actions} />;
  if (view.id === "session") return <SessionPanel snap={snap} actions={actions} />;
  if (view.id === "privacy") return <PrivacyPanel snap={snap} actions={actions} />;
  if (view.id === "record") return <RecordPanel snap={snap} actions={actions} />;
  return <CallPanel snap={snap} actions={actions} size={view.variant ?? "medium"} />;
}

function shapeVars(view: View, anchor: Anchor, top: number, detach = true) {
  const m = measure(view, anchor, detach);
  return {
    m,
    style: {
      "--w": `${m.w}px`,
      "--h": `${m.h}px`,
      "--r": `${m.r}px`,
      "--inset": `${m.inset}px`,
      "--gap": `${m.gap}px`,
      "--row": `${m.row}px`,
      "--bubble": `${m.bubble}px`,
      "--top": `${top}px`,
      "--pull-x": `${view.kind === "drop" ? view.shift : 0}px`,
    } as CSSProperties,
  };
}

function Island({
  anchor,
  view,
  snap,
  actions = staticActions,
  interactive = true,
  top = 14,
  detach = true,
  offset,
  jumpKey = 0,
  left,
  pinned = false,
  onGrab,
  grow = 0,
  ref,
}: {
  anchor: Anchor;
  view: View;
  snap: Snapshot;
  actions?: Actions;
  interactive?: boolean;
  top?: number;
  detach?: boolean;
  /** Live drag offset while the card is being torn off or moved. */
  offset?: { dx: number; dy: number };
  jumpKey?: number;
  left?: number;
  pinned?: boolean;
  onGrab?: (event: ReactPointerEvent<HTMLDivElement>) => void;
  /** Extra height while a card is being resized. */
  grow?: number;
  ref?: Ref<HTMLDivElement>;
}) {
  const root = useRef<HTMLDivElement | null>(null);
  const { m, style } = shapeVars(view, anchor, top, detach);
  const art = useArtTint(snap.track.art);
  const vid = useArtTint(VIDEO.still);
  // Edge glow: the rim picks up whatever is playing. Off for everything else.
  const lit = view.kind === "compact" || view.kind === "expanded" ? view.id : null;
  const glow =
    lit === "music" && snap.playing
      ? "var(--art)"
      : lit === "video" && snap.video.playing
        ? "var(--vid)"
        : lit === "call" && snap.callPhase === "live" && view.kind === "compact"
          ? providers[snap.provider].color
          : null;
  const bubble = view.kind === "compact" ? view.bubble : undefined;
  const viewKey = keyOf(view);
  const [ghost, setGhost] = useState<{ view: View; id: number } | null>(null);
  const previous = useRef<{ view: View; rects: Map<string, MorphRect> } | null>(null);
  const [hovered, setHovered] = useState(false);
  // On a Mac you can hover: the island leans in a little before you click.
  const peek = hovered && interactive && view.kind === "compact";

  const lean = peek ? 16 : 0;
  const dx = offset?.dx ?? 0;
  const dy = offset?.dy ?? 0;
  const torn = anchor === "notch" && !!offset;
  const y = m.y + dy;
  // While you pull the card away, a strand of the island stretches with it, then snaps.
  const stretching = torn && dy < TEAR_Y && Math.abs(dx) < TEAR_X;
  useShapeSpring(
    root,
    {
      w: m.w + lean,
      h: m.h + (peek ? 3 : 0) + grow,
      r: m.r,
      rt: torn ? m.r : m.rt,
      y,
      nw: torn ? NOTCH : m.nw + (m.y ? 0 : lean),
      dh: stretching ? Math.max(0, y - 20) : 0,
    },
    interactive,
    jumpKey,
  );
  const lastJumpSeen = useRef(jumpKey);

  // Matched geometry: elements shared by the old and new content fly to their new place,
  // while the old content blurs out on top of the morphing shape.
  useLayoutEffect(() => {
    const element = root.current;
    if (!element) return;
    const { rects, nodes } = measureMorphs(element);
    const before = previous.current;
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    const jumped = lastJumpSeen.current !== jumpKey;
    lastJumpSeen.current = jumpKey;
    if (before && interactive && !reduced && !jumped && keyOf(before.view) !== viewKey) {
      setGhost({ view: before.view, id: performance.now() });
      nodes.forEach((node, name) => {
        const from = before.rects.get(name);
        const to = rects.get(name);
        if (!from || !to || !to.h) {
          node.animate(
            [
              { opacity: 0, filter: "blur(4px)", transform: "scale(0.6)" },
              { opacity: 1, filter: "blur(0)", transform: "none" },
            ],
            { duration: 480, delay: 90, easing: morphEasing, fill: "backwards" },
          );
          return;
        }
        node.animate(
          [
            {
              transform: `translate(${from.cx - to.cx}px, ${from.cy - to.cy}px) scale(${from.h / to.h})`,
            },
            { transform: "none" },
          ],
          { duration: 600, easing: morphEasing },
        );
      });
    }
    previous.current = { view, rects };
  }, [viewKey, bubble, jumpKey]);
  // Keep the remembered view current (e.g. Orbit's highlighted tool), so the outgoing layer
  // shows what you actually dropped on, not what the file passed on its way in.
  useLayoutEffect(() => {
    if (previous.current) previous.current.view = view;
  });

  function setRef(node: HTMLDivElement | null) {
    root.current = node;
    if (typeof ref === "function") ref(node);
    else if (ref) (ref as { current: HTMLDivElement | null }).current = node;
  }

  return (
    <div
      ref={setRef}
      className={pinned ? "island quiet" : "island"}
      data-anchor={anchor}
      data-kind={view.kind}
      data-split={bubble !== undefined}
      data-detached={m.y > 0 || torn}
      data-grabbable={!!onGrab}
      data-held={!!offset}
      style={
        {
          ...style,
          "--art": art,
          "--vid": vid,
          ...(glow ? { "--glow": glow } : {}),
          "--pull-x": `${view.kind === "drop" ? view.shift : dx}px`,
          ...(left !== undefined ? { left } : {}),
        } as CSSProperties
      }
      inert={!interactive}
      onPointerDown={onGrab}
      onPointerEnter={(event) => event.pointerType === "mouse" && setHovered(true)}
      onPointerLeave={() => setHovered(false)}
    >
      {/* Shapes sit in a "goo" layer so the bubble melts out of the island. */}
      {glow && <span className="island-glow" aria-hidden="true" />}
      <div className="island-goo" aria-hidden="true">
        {anchor === "notch" && (
          <>
            <span className="island-notch" />
            <span className="island-drip" />
          </>
        )}
        <span className="island-body" />
        <span className="island-bubble" />
      </div>
      {anchor === "notch" && (
        <span className="notch-hardware" aria-hidden="true">
          <span className="shoulder shoulder-left" />
          <span className="shoulder shoulder-right" />
          <span className="lens" />
        </span>
      )}
      <div className="island-clip">
        {ghost && (
          <div
            key={ghost.id}
            className="island-layer ghost"
            style={shapeVars(ghost.view, anchor, top, detach).style}
            aria-hidden="true"
            inert
            onAnimationEnd={(event) => event.target === event.currentTarget && setGhost(null)}
          >
            <IslandContent view={ghost.view} snap={snap} actions={staticActions} />
          </div>
        )}
        <div className="island-layer" key={viewKey}>
          <IslandContent view={view} snap={snap} actions={actions} />
        </div>
        {pinned && <span className="pin-grabber" aria-hidden="true" />}
      </div>
      {bubble && (
        <button
          key={bubble}
          type="button"
          className="island-minimal"
          aria-label={`${labels[bubble]}. Expand`}
          onClick={() => actions.openBubble(bubble)}
        >
          {minimal(bubble, snap)}
        </button>
      )}
    </div>
  );
}

/* ---------- Devices ---------- */

const appMenus: Record<string, string[]> = {
  Music: ["File", "Edit", "Song", "View", "Controls"],
  Finder: ["File", "Edit", "View", "Go", "Window"],
  WhatsApp: ["File", "Edit", "Chat", "View", "Window"],
};

function MenuBar({ full = true, app = "Music" }: { full?: boolean; app?: string }) {
  return (
    <div className="menubar" aria-hidden="true">
      <div className="mb-side">
        <Glyph name="apple" size={14} />
        <strong>{app}</strong>
        {full && (appMenus[app] ?? appMenus.Music).map((item) => <span key={item}>{item}</span>)}
      </div>
      <div className="mb-side">
        {full && (
          <>
            <Glyph name="battery" size={20} />
            <Glyph name="wifi" size={14} />
            <Glyph name="search" size={13} />
            <Glyph name="controls" size={14} />
          </>
        )}
        <span>{full ? "Tue Jun 10\u2002 9:41 AM" : "9:41"}</span>
      </div>
    </div>
  );
}

function Taskbar({ apps }: { apps?: ReactNode }) {
  return (
    <div className="taskbar">
      <div className="tb-apps" aria-hidden="true">
        <span className="tb-icon tb-start">
          <Glyph name="windows" size={18} />
        </span>
        <span className="tb-icon">
          <Glyph name="search" size={17} />
        </span>
        <span className="tb-icon">
          <span className="app-folder" />
        </span>
        <span className="tb-icon">
          <span className="app-browser" />
        </span>
        <span className="tb-icon">
          <span className="app-mail" />
        </span>
      </div>
      {apps}
      <div className="tb-tray" aria-hidden="true">
        <Glyph name="wifi" size={14} />
        <Glyph name="volume" size={15} />
        <Glyph name="battery" size={19} />
        <span>
          9:41 AM
          <br />
          6/10/2025
        </span>
      </div>
    </div>
  );
}

type ScreenProps = HTMLAttributes<HTMLDivElement> & { ref?: Ref<HTMLDivElement> };

function MacBook({
  children,
  screen,
  app,
}: {
  children: ReactNode;
  screen?: ScreenProps;
  app?: string;
}) {
  return (
    <div className="macbook">
      <div className="mb-frame">
        <div className="screen" {...screen}>
          <img className="wall" src={WALL} alt="" draggable={false} />
          <MenuBar app={app} />
          <span className="hw-notch" aria-hidden="true" />
          {children}
        </div>
      </div>
      <div className="mb-base" />
    </div>
  );
}

function Monitor({
  children,
  screen,
  apps,
}: {
  children: ReactNode;
  screen?: ScreenProps;
  apps?: ReactNode;
}) {
  return (
    <div className="monitor">
      <div className="mon-frame">
        <div className="screen screen-win" {...screen}>
          <img className="wall" src={WALL} alt="" draggable={false} />
          <Taskbar apps={apps} />
          {children}
        </div>
      </div>
      <div className="mon-neck" />
      <div className="mon-foot" />
    </div>
  );
}

/* ---------- Apps on the desktop ---------- */

type AppId = "finder" | "whatsapp";
type Box = { x: number; y: number; w: number; h: number };
type ChatMessage = {
  id: string;
  from: "me" | "them";
  text?: string;
  files?: ShelfFile[];
  time: string;
};

// The WhatsApp window on the 960 × 600 canvas. Its chat pane is the drop zone.
const WIN: Box = { x: (SCREEN_W - 760) / 2, y: 56, w: 760, h: 540 };
const SIDEBAR = 210;
const chatZone = (box: Box): Box => ({
  x: box.x + (box.w >= 480 ? SIDEBAR : 0),
  y: box.y + 30,
  w: box.w - (box.w >= 480 ? SIDEBAR : 0),
  h: box.h - 30,
});
const inside = (box: Box, x: number, y: number) =>
  x >= box.x && x <= box.x + box.w && y >= box.y && y <= box.y + box.h;

const chatSeed: ChatMessage[] = [
  {
    id: "m1",
    from: "them",
    text: "Can you send the roadmap and the hero shot before review?",
    time: "9:32",
  },
  { id: "m2", from: "me", text: "Yep, pulling them together now", time: "9:34" },
];
const chats = [
  { person: people.maya, last: "Can you send the roadmap…", time: "9:32" },
  { person: people.ravi, last: "Shipping it tonight", time: "9:10" },
  { person: people.ana, last: "Photo", time: "Yesterday" },
  { person: people.leo, last: "Sounds good", time: "Monday" },
];

function AppIcon({ id, size = 40 }: { id: AppId | "music" | "safari"; size?: number }) {
  return (
    <span
      className="app-icon"
      data-app={id}
      style={{ width: size, height: size }}
      aria-hidden="true"
    >
      {id === "whatsapp" && <Glyph name="whatsapp" size={Math.round(size * 0.62)} color="#fff" />}
      {id === "music" && <Glyph name="note" size={Math.round(size * 0.52)} color="#fff" />}
      {id === "finder" && <span className="finder-face" />}
      {id === "safari" && <span className="safari-dial" />}
    </span>
  );
}

function Dock({ front, onSwitch }: { front: AppId; onSwitch?: (app: AppId) => void }) {
  const apps: { id: AppId | "music" | "safari"; label: string }[] = [
    { id: "finder", label: "Finder" },
    { id: "safari", label: "Safari" },
    { id: "music", label: "Music" },
    { id: "whatsapp", label: "WhatsApp" },
  ];
  return (
    <div className="dock" role="toolbar" aria-label="Dock">
      {apps.map((app) => {
        const switchable = app.id === "finder" || app.id === "whatsapp";
        return (
          <button
            key={app.id}
            type="button"
            className="dock-item"
            aria-label={switchable ? `Switch to ${app.label}` : app.label}
            aria-pressed={switchable ? front === app.id : undefined}
            data-running={app.id === "finder" || app.id === "music" || app.id === "whatsapp"}
            onClick={switchable ? () => onSwitch?.(app.id as AppId) : undefined}
          >
            <AppIcon id={app.id} />
          </button>
        );
      })}
    </div>
  );
}

function FileBubble({ files }: { files: ShelfFile[] }) {
  const images = files.filter((file) => file.thumb);
  const docs = files.filter((file) => !file.thumb);
  return (
    <>
      {images.length > 0 && (
        <span className="bubble-photos" data-count={Math.min(images.length, 4)}>
          {images.slice(0, 4).map((file) => (
            <span key={file.id} style={{ backgroundImage: `url(${file.thumb})` }} />
          ))}
        </span>
      )}
      {docs.map((file) => (
        <span className="bubble-doc" key={file.id}>
          <FileIcon file={file} size={30} />
          <span>
            <strong>{file.name}</strong>
            <small>
              {fileStyle[file.kind][1]} · {file.kind === "zip" ? "18.4 MB" : "2.1 MB"}
            </small>
          </span>
        </span>
      ))}
    </>
  );
}

function ChatWindow({
  box = WIN,
  open,
  hot = 0,
  messages,
  platform,
}: {
  box?: Box;
  open: boolean;
  /** How many files are hovering over the chat, ready to drop. */
  hot?: number;
  messages: ChatMessage[];
  platform: Platform;
}) {
  const wide = box.w >= 480;
  return (
    <div
      className="chat-window"
      data-open={open}
      data-platform={platform}
      style={{ left: box.x, top: box.y, width: box.w, height: box.h }}
      aria-hidden={!open}
      inert={!open}
    >
      <div className="cw-title">
        {platform === "mac" ? (
          <span className="lights">
            <i />
            <i />
            <i />
          </span>
        ) : (
          <span className="cw-app">
            <AppIcon id="whatsapp" size={16} />
            WhatsApp
          </span>
        )}
        {platform === "windows" && (
          <span className="caption-buttons">
            <i />
            <i />
            <i />
          </span>
        )}
      </div>
      <div className="cw-body">
        {wide && (
          <aside className="cw-side">
            <span className="cw-search">Search</span>
            {chats.map((chat, index) => (
              <span className="cw-chat" data-active={index === 0} key={chat.person.name}>
                <Avatar person={chat.person} size={34} />
                <span>
                  <strong>{chat.person.name}</strong>
                  <small>{chat.last}</small>
                </span>
                <time>{chat.time}</time>
              </span>
            ))}
          </aside>
        )}
        <section className="cw-main">
          <header className="cw-head">
            <Avatar person={people.maya} size={30} />
            <span>
              <strong>Maya Chen</strong>
              <small>online</small>
            </span>
          </header>
          <div className="cw-messages">
            {messages.map((message) => (
              <div
                className="msg"
                data-from={message.from}
                data-files={!!message.files}
                key={message.id}
              >
                {message.text}
                {message.files && <FileBubble files={message.files} />}
                <span className="msg-meta">
                  {message.time}
                  {message.from === "me" && (
                    <span className="msg-ticks">
                      <Glyph name="tick" size={15} />
                    </span>
                  )}
                </span>
              </div>
            ))}
          </div>
          <footer className="cw-compose">
            <span>Type a message</span>
            <Glyph name="mic" size={16} />
          </footer>
          <div className="cw-drop" data-hot={hot > 0}>
            <span>
              <Glyph name="whatsapp" size={22} />
              Send {hot > 1 ? `${hot} items` : "it"} to Maya Chen
            </span>
          </div>
        </section>
      </div>
    </div>
  );
}

type Mini_ = { x: number; y: number; w: number; bare: boolean; held: boolean };
type Corner = "tl" | "tr" | "bl" | "br" | "t" | "b" | "l" | "r";
type Mini = Mini_ & { sizing?: boolean };
/** Never too small to watch, never bigger than most of the screen. */
const MINI_MIN = 280;
const MINI_MAX = Math.round(SCREEN_W * 0.7);
const MINI_STOPS: [number, string][] = [
  [320, "Small"],
  [480, "Medium"],
  [640, "Large"],
];

/**
 * The video, popped out of the notch: drag it anywhere, resize from any corner (16:9 locked),
 * double-click to enlarge, hide the controls for a clean picture.
 */
function MiniPlayer({
  mini,
  snap,
  actions,
  showUi = false,
  onMove,
  onResize,
  onPinch,
  onEnlarge,
  onBare,
  onReturn,
  onClose,
}: {
  mini: Mini;
  snap: Snapshot;
  actions: Actions;
  showUi?: boolean;
  onMove?: (event: ReactPointerEvent<HTMLElement>) => void;
  onResize?: (event: ReactPointerEvent<HTMLSpanElement>, corner: Corner) => void;
  onPinch?: (delta: number) => void;
  onEnlarge?: () => void;
  onBare?: () => void;
  onReturn?: () => void;
  onClose?: () => void;
}) {
  const { position, playing } = snap.video;
  const big = mini.w >= 480;
  const frame = useRef<HTMLDivElement>(null);
  // Pinch on the trackpad (or Ctrl + scroll) resizes around the centre. Needs a non-passive listener.
  useEffect(() => {
    const element = frame.current;
    if (!element || !onPinch) return;
    const onWheel = (event: WheelEvent) => {
      if (!event.ctrlKey) return;
      event.preventDefault();
      onPinch(-event.deltaY * 1.5);
    };
    element.addEventListener("wheel", onWheel, { passive: false });
    return () => element.removeEventListener("wheel", onWheel);
  }, [onPinch]);
  const stop = MINI_STOPS.find(([w]) => Math.abs(w - mini.w) < 2)?.[1];
  return (
    <div
      ref={frame}
      className="mini"
      data-sizing={!!mini.sizing}
      data-bare={mini.bare}
      data-held={mini.held}
      data-ui={showUi}
      style={{ left: mini.x, top: mini.y, width: mini.w, height: (mini.w * 9) / 16 }}
      onPointerDown={onMove}
      onDoubleClick={(event) => {
        if (!(event.target as Element).closest("button, [role=slider]")) onEnlarge?.();
      }}
      role="group"
      aria-label={`${VIDEO.title} miniplayer`}
    >
      <div className="mini-frame" style={videoFrame(position / VIDEO.length)} />
      <div className="mini-ui">
        <div className="mini-top">
          <button
            type="button"
            className="mini-btn"
            aria-label="Back to the notch"
            onClick={onReturn}
          >
            <Glyph name="toNotch" size={15} />
          </button>
          <span className="mini-title">{VIDEO.title}</span>
          <button
            type="button"
            className="mini-btn"
            aria-label={big ? "Shrink" : "Enlarge"}
            onClick={onEnlarge}
          >
            <Glyph name={big ? "shrink" : "enlarge"} size={14} />
          </button>
          <button
            type="button"
            className="mini-btn mini-eye"
            aria-label={mini.bare ? "Show controls" : "Hide controls"}
            aria-pressed={mini.bare}
            onClick={onBare}
          >
            <Glyph name={mini.bare ? "eye" : "eyeOff"} size={15} />
          </button>
          <button type="button" className="mini-btn" aria-label="Close" onClick={onClose}>
            <Glyph name="xmark" size={11} />
          </button>
        </div>
        <div className="mini-mid">
          <button type="button" aria-label="Back 10 seconds" onClick={() => actions.skipVideo(-10)}>
            <Glyph name="back10" size={big ? 30 : 24} />
          </button>
          <button
            type="button"
            className="mini-play"
            aria-label={playing ? "Pause" : "Play"}
            onClick={actions.toggleVideo}
          >
            <span className="swap" key={playing ? "pause" : "play"}>
              <Glyph name={playing ? "pause" : "play"} size={big ? 28 : 22} />
            </span>
          </button>
          <button
            type="button"
            aria-label="Forward 10 seconds"
            onClick={() => actions.skipVideo(10)}
          >
            <Glyph name="fwd10" size={big ? 30 : 24} />
          </button>
        </div>
        <div className="mini-bottom">
          <Scrubber
            position={position}
            length={VIDEO.length}
            onSeek={actions.seekVideo}
            label="Video position"
            preview={(fraction) => <span className="np-thumb" style={videoFrame(fraction)} />}
          />
        </div>
      </div>
      {mini.sizing && (
        <span className="mini-size num" aria-live="polite">
          {stop ? `${stop} · ` : ""}
          {Math.round(mini.w)} × {Math.round((mini.w * 9) / 16)}
        </span>
      )}
      {(["tl", "tr", "bl", "br", "t", "b", "l", "r"] as Corner[]).map((corner) => (
        <span
          key={corner}
          className="mini-grip"
          data-corner={corner}
          aria-hidden="true"
          onPointerDown={(event) => onResize?.(event, corner)}
        />
      ))}
    </div>
  );
}

/** Files being dragged: a fanned stack whose back cards trail the pointer on springs. */
function DragStack({
  files,
  x,
  y,
  phase,
  scale = 1,
  to,
  badge = true,
  spread = [0, 0],
}: {
  badge?: boolean;
  /** Static offset per back card, to show the trail in a still frame. */
  spread?: [number, number];
  files: ShelfFile[];
  x: number;
  y: number;
  phase: Drag["phase"];
  scale?: number;
  to?: { x: number; y: number }[];
}) {
  const fan = [-3, 7, -10, 12];
  return (
    <div className="drag-stack" data-phase={phase} aria-hidden="true">
      {files.slice(0, 4).map((file, index) => {
        const at =
          phase === "drag"
            ? { x: x + spread[0] * index, y: y + spread[1] * index }
            : phase === "return"
              ? { x: file.x, y: file.y }
              : (to?.[index] ?? to?.[0] ?? { x, y });
        return (
          <div
            key={file.id}
            className="drag-card"
            style={
              {
                left: at.x,
                top: at.y,
                zIndex: 10 - index,
                "--i": index,
                "--r": phase === "drag" || phase === "drop" ? `${fan[index]}deg` : "0deg",
                "--s": scale,
              } as CSSProperties
            }
          >
            <FileIcon file={file} size={50} />
            {index === 0 && badge && files.length > 1 && phase === "drag" && (
              <span className="count-badge">{files.length}</span>
            )}
          </div>
        );
      })}
    </div>
  );
}

/** Renders fixed-size artwork scaled to fit its container, optionally cropped to the center. */
function Stage({
  width,
  visible = width,
  height,
  className = "",
  animated = false,
  children,
}: {
  width: number;
  visible?: number;
  height: number;
  className?: string;
  animated?: boolean;
  children: ReactNode;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [scale, setScale] = useState(0);
  const [ready, setReady] = useState(false);
  useEffect(() => {
    // Only animate zoom changes, never the first layout.
    const frame = requestAnimationFrame(() => setReady(true));
    return () => cancelAnimationFrame(frame);
  }, []);

  useLayoutEffect(() => {
    const element = ref.current;
    if (!element) return;
    const update = () => setScale(element.clientWidth / visible);
    update();
    const observer = new ResizeObserver(update);
    observer.observe(element);
    return () => observer.disconnect();
  }, [visible]);

  return (
    <div
      ref={ref}
      className={`stage ${className} ${animated && ready ? "stage-animated" : ""}`}
      style={{ height: height * scale }}
    >
      <div
        className="stage-inner"
        style={{ width, transform: `scale(${scale}) translateX(${-(width - visible) / 2}px)` }}
      >
        {children}
      </div>
    </div>
  );
}

function useNarrow() {
  const query = "(max-width: 734px)";
  const [narrow, setNarrow] = useState(() => window.matchMedia(query).matches);
  useEffect(() => {
    const media = window.matchMedia(query);
    const update = () => setNarrow(media.matches);
    media.addEventListener("change", update);
    return () => media.removeEventListener("change", update);
  }, []);
  return narrow;
}

/* ---------- Hero demo ---------- */

type Platform = "mac" | "windows";

const outputs = ["AirPods Pro", "MacBook Pro Speakers", "Living Room"];

// Desktop files live on the 960 × 600 screen canvas.
const deskFiles: ShelfFile[] = [
  { id: "roadmap", name: "Roadmap.pdf", kind: "pdf", x: SCREEN_W - 90, y: 118 },
  { id: "shot", name: "Hero Shot.png", kind: "image", thumb: ART, x: SCREEN_W - 180, y: 118 },
  { id: "assets", name: "Assets.zip", kind: "zip", x: SCREEN_W - 90, y: 214 },
];
const NOTCH_X = SCREEN_W / 2;

type Drag = {
  /** The grabbed file comes first; the rest of the selection trails behind it. */
  files: ShelfFile[];
  x: number;
  y: number;
  /** drop: sucked into a point. return: back where they came from. place: set down at `to`. */
  phase: "drag" | "drop" | "return" | "place";
  target: DropTarget;
  from: "desk" | "shelf" | "os";
  external?: boolean;
  to?: { x: number; y: number }[];
};

/** 0 far away → 1 at the notch. The island starts to sense a file as it gets close. */
function proximity(x: number, y: number) {
  const distance = Math.hypot((x - NOTCH_X) * 0.7, Math.max(0, y - 30));
  return Math.max(0, Math.min(1, 1 - distance / 150));
}

function kindFromType(type: string, name = ""): ShelfFile["kind"] {
  if (type.startsWith("image/")) return "image";
  if (type.startsWith("audio/") || /\.(mp3|wav|m4a|aac|flac)$/i.test(name)) return "audio";
  if (type.startsWith("video/") || /\.(mp4|mov|webm|mkv)$/i.test(name)) return "video";
  if (/pdf/.test(type) || /\.pdf$/i.test(name)) return "pdf";
  if (/zip|compressed/.test(type) || /\.(zip|rar|7z|gz)$/i.test(name)) return "zip";
  return "doc";
}

function fromFile(file: File, index: number): ShelfFile {
  const name = file.name || "Untitled";
  const kind = kindFromType(file.type, name);
  return {
    id: `${Date.now()}-${index}-${name}`,
    name,
    kind,
    thumb: kind === "image" ? URL.createObjectURL(file) : undefined,
    x: 0,
    y: 0,
    external: true,
  };
}

function DesktopFiles({
  files,
  dragging = [],
  selected = [],
  onGrab,
  onHover,
}: {
  files: ShelfFile[];
  dragging?: string[];
  selected?: string[];
  onGrab: (file: ShelfFile, event: ReactPointerEvent<HTMLButtonElement>) => void;
  onHover: (file: ShelfFile | null) => void;
}) {
  return (
    <>
      {files.map((file) => (
        <button
          key={file.id}
          type="button"
          className="desk-file"
          data-dragging={dragging.includes(file.id)}
          data-selected={selected.includes(file.id)}
          style={{ left: file.x, top: file.y }}
          aria-label={`${file.name}. Drag onto the notch, or press Control Shift for Orbit. Shift-click to select more`}
          aria-pressed={selected.includes(file.id)}
          aria-keyshortcuts="Control+Shift"
          onPointerDown={(event) => onGrab(file, event)}
          onPointerEnter={() => onHover(file)}
          onPointerLeave={() => onHover(null)}
          onFocus={() => onHover(file)}
          onBlur={() => onHover(null)}
        >
          <span className="desk-icon">
            <FileIcon file={file} size={50} />
          </span>
          <span className="desk-name">{file.name}</span>
        </button>
      ))}
    </>
  );
}

function Hero({
  platform,
  setPlatform,
}: {
  platform: Platform;
  setPlatform: (p: Platform) => void;
}) {
  const narrow = useNarrow();
  const [active, setActive] = useState<ActivityId[]>([]);
  const [expanded, setExpanded] = useState<ActivityId | null>(null);
  const [alert, setAlert] = useState<{ id: AlertId; at: number } | null>(null);
  const [now, setNow] = useState(() => Date.now());
  const [music, setMusic] = useState({
    index: 0,
    offset: 48,
    since: 0,
    playing: true,
    liked: false,
    output: 0,
  });
  // Calls resize freely; the layout follows the height.
  const [callSize, setCallSize] = useState<CallLayout>("medium");
  const callSizeRef = useRef(callSize);
  callSizeRef.current = callSize;
  const [resizeGhost, setResizeGhost] = useState<Box | null>(null);
  const [ended, setEnded] = useState<Snapshot["ended"]>(undefined);
  const [shareFiles, setShareFiles] = useState<ShelfFile[] | null>(null);
  const [notes, setNotes] = useState<Note[]>([]);
  const [replying, setReplying] = useState(false);
  const [replyTo, setReplyTo] = useState<Snapshot["replyTo"]>(undefined);
  const [clips, setClips] = useState<Clip[]>(clipSeed);
  const [clipOpen, setClipOpen] = useState(false);
  const [copied, setCopied] = useState<Clip | undefined>(undefined);
  const [flash, setFlash] = useState(0);
  const [downloads, setDownloads] = useState<
    (Omit<Download, "progress"> & { at: number; since: number; duration: number })[]
  >([]);
  const [lastDownload, setLastDownload] = useState<Snapshot["lastDownload"]>(undefined);
  const [mini, setMini] = useState<Mini | null>(null);
  const [videoW, setVideoW] = useState(440);
  const [levels, setLevels] = useState<Record<HudKind, number>>({
    volume: 0.56,
    brightness: 0.75,
    keyboard: 0.38,
  });
  const [hud, setHud] = useState<{ kind: HudKind; at: number } | null>(null);
  const [privacy, setPrivacy] = useState<Snapshot["privacy"]>(undefined);
  const [record, setRecord] = useState<{ since: number; total: number; paused: boolean } | null>(
    null,
  );
  const [toast, setToast] = useState<Snapshot["toast"]>(undefined);
  const [lyrics, setLyrics] = useState(false);
  const [batteriesOpen, setBatteriesOpen] = useState(false);
  const [commandOpen, setCommandOpen] = useState(false);
  const [timerTotal, setTimerTotal] = useState(TIMER_MS);
  const visibleRef = useRef<Note[]>([]);
  const [stackOpen, setStackOpen] = useState(false);
  const [stackTab, setStackTabState] = useState<StackTab>("tasks");
  const [tasks, setTasks] = useState(taskSeed);
  const [ideas, setIdeas] = useState(ideaSeed);
  const [session, setSession] = useState<{
    mode: SessionMode;
    until: number;
    left: number;
    length: number;
    paused: boolean;
  } | null>(null);
  const miniRef = useRef(mini);
  miniRef.current = mini;
  const [video, setVideo] = useState({ offset: 312, since: 0, playing: true });
  const [toolRun, setToolRun] = useState<{ tool: Tool; files: ShelfFile[] } | null>(null);
  // Orbit opened from the keyboard (⌃⇧ over a file), Capricorn-style.
  const [orbitFiles, setOrbitFiles] = useState<ShelfFile[] | null>(null);
  const [aim, setAim] = useState<{ x: number; y: number } | null>(null);
  const hoveredFile = useRef<ShelfFile | null>(null);
  const [timer, setTimer] = useState({ until: 0, left: TIMER_MS, paused: false });
  const [call, setCall] = useState({
    provider: "facetime" as ProviderId,
    phase: "ringing" as "ringing" | "live",
    startedAt: 0,
    muted: false,
    camera: true,
    sharing: false,
  });
  // Tear-off: a card pulled away from the notch can be pinned anywhere on the desktop.
  const [tear, setTear] = useState<{
    id: ActivityId;
    mode: "notch" | "pin";
    dx: number;
    dy: number;
  } | null>(null);
  const [pinned, setPinned] = useState<{
    id: ActivityId;
    x: number;
    y: number;
    jump: number;
  } | null>(null);
  const [notchJump, setNotchJump] = useState(0);
  const [focusOn, setFocusOn] = useState(false);
  const [zoomed, setZoomed] = useState(false);
  const [desk, setDesk] = useState(deskFiles);
  const [shelf, setShelf] = useState<ShelfFile[]>([]);
  const [send, setSend] = useState<Send | null>(null);
  const [selected, setSelected] = useState<string[]>([]);
  const [band, setBand] = useState<Box | null>(null);
  // Which app is in front. Switching apps never touches what is waiting on the Shelf.
  const [front, setFront] = useState<AppId>("finder");
  const frontRef = useRef<AppId>("finder");
  frontRef.current = front;
  const [messages, setMessages] = useState<ChatMessage[]>(chatSeed);
  const suppressClick = useRef(false);
  const [drag, setDragState] = useState<Drag | null>(null);
  const dragRef = useRef<Drag | null>(null);
  const grabOffset = useRef({ dx: 0, dy: 0 });
  const screenRef = useRef<HTMLDivElement>(null);
  const islandRef = useRef<HTMLDivElement>(null);
  const touched = useRef(false);
  const restoreFocus = useRef(false);

  const track = tracks[music.index];
  const lifted = drag?.from === "shelf" && drag.phase === "drag" ? drag.files.map((f) => f.id) : [];
  const position = music.playing
    ? Math.max(music.offset, music.offset + (now - music.since) / 1000)
    : music.offset;
  const held = session ? heldNotes(session.mode, notes) : [];
  const visibleNotes = notes.filter((note) => !held.includes(note));
  visibleRef.current = visibleNotes;
  const videoPosition = Math.min(
    VIDEO.length,
    video.playing ? video.offset + Math.max(0, (now - video.since) / 1000) : video.offset,
  );
  const callSeconds = call.phase === "live" ? Math.max(0, (now - call.startedAt) / 1000) : 0;
  // Rotate the active speaker; one extra slot means "you" are talking.
  const crowd = providers[call.provider].people.length;
  const slot = Math.floor(callSeconds / 2.2) % (crowd + 1);
  const speaking = call.phase === "live" && slot < crowd ? slot : -1;
  const snap: Snapshot = {
    track,
    position: Math.min(position, track.length),
    playing: music.playing,
    timerLeft: timer.paused ? timer.left : Math.min(timerTotal, Math.max(0, timer.until - now)),
    timerPaused: timer.paused,
    callPhase: call.phase,
    callSeconds,
    muted: call.muted,
    provider: call.provider,
    camera: call.camera,
    sharing: call.sharing,
    speaking,
    focusOn,
    // Files lifted out of the Shelf leave it while they're in your hand.
    shelf: lifted.length ? shelf.filter((file) => !lifted.includes(file.id)) : shelf,
    send,
    toolRun,
    liked: music.liked,
    output: outputs[music.output],
    video: { position: videoPosition, playing: video.playing },
    ended,
    shareFiles: shareFiles ?? [],
    notes: visibleNotes,
    clips,
    downloads: downloads.map((item) => ({
      ...item,
      progress: item.paused ? item.at : Math.min(1, item.at + (now - item.since) / item.duration),
    })),
    replyTo,
    copied,
    lastDownload,
    stack: { tab: stackTab, tasks, ideas },
    session: session
      ? {
          mode: session.mode,
          length: session.length,
          paused: session.paused,
          left: session.paused ? session.left : Math.max(0, session.until - now),
          held: heldNotes(session.mode, notes).length,
        }
      : undefined,
    hud: hud ? { kind: hud.kind, level: levels[hud.kind] } : undefined,
    privacy,
    record: record
      ? {
          paused: record.paused,
          seconds: (record.total + (record.paused ? 0 : Math.max(0, now - record.since))) / 1000,
        }
      : undefined,
    toast,
    lyrics,
    timerTotal,
  };

  const shown = active.filter(
    (id) =>
      id !== pinned?.id &&
      !(id === "shelf" && snap.shelf.length === 0) &&
      // A popped-out video lives in its own window, not the notch.
      !(id === "video" && mini),
  );
  const sizeVariant = callSize === "medium" ? undefined : callSize;
  const primary = shown.at(-1);
  const secondary = shown.at(-2);
  const ringing = shown.includes("call") && call.phase === "ringing";
  let view: View = { kind: "idle" };
  const orbitTop = platform === "mac" ? BAR + DETACH_GAP : 14;
  // Files on their way out of the Shelf never open Orbit.
  const orbitSubject = drag ? (drag.from === "shelf" ? null : drag.files) : orbitFiles;
  const point = drag ? { x: drag.x, y: drag.y } : (aim ?? { x: -999, y: -999 });
  const pick = orbitSubject
    ? orbitPick(point.x, point.y, orbitTop, toolsFor(orbitSubject))
    : { inside: false, target: null, spin: 0 };
  const pull = !orbitSubject
    ? 0
    : drag
      ? drag.phase === "drop"
        ? 1
        : drag.phase === "drag"
          ? Math.max(proximity(drag.x, drag.y), pick.inside ? 1 : 0)
          : 0
      : 1;
  if (orbitSubject && pull > 0)
    view = {
      kind: "drop",
      pull,
      files: orbitSubject,
      target: drag?.phase === "drop" ? drag.target : pull > 0.6 ? pick.target : null,
      spin: pick.spin,
      shift: 0,
    };
  else if (shareFiles) view = { kind: "share" };
  else if (alert) view = { kind: "alert", id: alert.id };
  // Sessions hold notifications back; they are delivered when it ends.
  else if (visibleNotes.length) view = { kind: "notify", replying };
  else if (clipOpen) view = { kind: "clipboard" };
  else if (stackOpen) view = { kind: "stack" };
  else if (commandOpen) view = { kind: "command" };
  else if (hud) view = { kind: "hud", hud: hud.kind };
  else if (batteriesOpen) view = { kind: "batteries" };
  else if (ringing) view = { kind: "expanded", id: "call", variant: "ringing" };
  else if (expanded && shown.includes(expanded))
    view = {
      kind: "expanded",
      id: expanded,
      variant: expanded === "call" ? sizeVariant : undefined,
      box: expanded === "video" ? videoCard(videoW) : undefined,
    };
  else if (primary) view = { kind: "compact", id: primary, bubble: secondary };
  const viewKey = keyOf(view);
  const collapsible =
    (view.kind === "expanded" && !ringing) ||
    view.kind === "share" ||
    view.kind === "clipboard" ||
    view.kind === "stack" ||
    view.kind === "command";
  function collapse() {
    setExpanded(null);
    setShareFiles(null);
    setClipOpen(false);
    setStackOpen(false);
    setCommandOpen(false);
  }

  // The level HUD stays 1.6 s after the last change, longer while you hover or scrub it.
  useEffect(() => {
    if (!hud) return;
    let timer = 0;
    const check = () => {
      if (islandRef.current?.matches(":hover")) timer = window.setTimeout(check, 800);
      else setHud(null);
    };
    timer = window.setTimeout(check, 1600);
    return () => window.clearTimeout(timer);
  }, [hud?.at]);

  // Hovering the idle notch for half a second shows device batteries.
  useEffect(() => {
    const element = islandRef.current;
    if (!element) return;
    let timer = 0;
    const enter = () => {
      if (element.dataset.kind !== "idle" && element.dataset.kind !== "batteries") return;
      timer = window.setTimeout(() => setBatteriesOpen(true), 500);
    };
    const leave = () => {
      window.clearTimeout(timer);
      setBatteriesOpen(false);
    };
    element.addEventListener("pointerenter", enter);
    element.addEventListener("pointerleave", leave);
    return () => {
      element.removeEventListener("pointerenter", enter);
      element.removeEventListener("pointerleave", leave);
      window.clearTimeout(timer);
    };
  }, []);

  // ⌘K (Ctrl+K on Windows) opens the command bar.
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (!(event.metaKey || event.ctrlKey) || event.key.toLowerCase() !== "k") return;
      event.preventDefault();
      touched.current = true;
      setCommandOpen((open) => !open);
    };
    document.addEventListener("keydown", onKeyDown);
    return () => document.removeEventListener("keydown", onKeyDown);
  }, []);

  function showToast(next: NonNullable<Snapshot["toast"]>) {
    setToast(next);
    showAlert("toast");
  }
  function bumpHud(kind: HudKind) {
    touched.current = true;
    setLevels((l) => ({ ...l, [kind]: l[kind] >= 0.99 ? 0.25 : Math.min(1, l[kind] + 0.125) }));
    setHud({ kind, at: Date.now() });
  }

  useEffect(() => {
    if (pinned && !active.includes(pinned.id)) setPinned(null);
  }, [active, pinned]);

  const ticking = active.length > 0;
  useEffect(() => {
    if (!ticking) return;
    setNow(Date.now());
    const interval = window.setInterval(() => setNow(Date.now()), 250);
    return () => window.clearInterval(interval);
  }, [ticking]);

  useEffect(() => {
    if (active.includes("timer") && !timer.paused && now >= timer.until) {
      removeActivity("timer");
      showAlert("timerDone");
    }
    if (active.includes("music") && music.playing && position >= track.length) {
      setMusic((m) => ({
        ...m,
        index: (m.index + 1) % tracks.length,
        offset: 0,
        since: Date.now(),
        playing: true,
      }));
    }
    // Only re-check when the clock ticks.
  }, [now]);

  useEffect(() => {
    if (!alert) return;
    const timeout = window.setTimeout(
      () => setAlert(null),
      alert.id === "airdrop" || alert.id === "tool" ? 3400 : alert.id === "airpods" ? 3000 : 2300,
    );
    return () => window.clearTimeout(timeout);
  }, [alert]);

  // A short, self-running intro so the island is alive on arrival.
  useEffect(() => {
    const start = window.setTimeout(() => !touched.current && startMusic(), 1100);
    const pods = window.setTimeout(() => !touched.current && showAlert("airpods"), 3600);
    return () => {
      window.clearTimeout(start);
      window.clearTimeout(pods);
    };
  }, []);

  useEffect(() => {
    if (!collapsible) return;
    const onPointerDown = (event: PointerEvent) => {
      if (!islandRef.current?.contains(event.target as Node)) collapse();
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      restoreFocus.current = islandRef.current?.contains(document.activeElement) ?? false;
      collapse();
    };
    document.addEventListener("pointerdown", onPointerDown);
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown);
      document.removeEventListener("keydown", onKeyDown);
    };
  }, [collapsible]);

  // Keep keyboard focus inside the island when its content is swapped.
  useEffect(() => {
    if (!restoreFocus.current) return;
    restoreFocus.current = false;
    islandRef.current?.querySelector<HTMLButtonElement>("button")?.focus({ preventScroll: true });
  }, [viewKey]);

  function addActivity(id: ActivityId) {
    setActive((list) => [...list.filter((item) => item !== id), id]);
  }

  function removeActivity(id: ActivityId) {
    setActive((list) => list.filter((item) => item !== id));
    setExpanded((current) => (current === id ? null : current));
  }

  function startMusic() {
    setMusic((m) => ({ ...m, since: Date.now(), playing: true }));
    addActivity("music");
  }

  function showAlert(id: AlertId) {
    setAlert({ id, at: Date.now() });
  }

  function setDrag(next: Drag | null) {
    dragRef.current = next;
    setDragState(next);
  }

  function canvasPoint(event: { clientX: number; clientY: number }) {
    const box = screenRef.current!.getBoundingClientRect();
    const scale = box.width / SCREEN_W;
    return { x: (event.clientX - box.left) / scale, y: (event.clientY - box.top) / scale };
  }

  function deliver(files: ShelfFile[], target: string) {
    if (target === "shelf") {
      setShelf((list) => [...list, ...files]);
      setDesk((list) => list.filter((file) => !files.some((item) => item.id === file.id)));
      setSelected([]);
      setExpanded(null);
      addActivity("shelf");
    } else if (target === "share") {
      setShareFiles(files);
    } else if (target in sendTargets) {
      setSend({ via: target as Via, files });
      showAlert("airdrop");
      if (target === "whatsapp") window.setTimeout(() => postToChat(files), 1900);
    } else {
      const run = toolsFor(files).find((item) => item.id === target);
      if (!run) return;
      setToolRun({ tool: run, files });
      showAlert("tool");
    }
  }

  function postToChat(files: ShelfFile[]) {
    // The demo clock is frozen at 9:41, like the menu bar.
    const time = "9:41";
    setMessages((list) => [...list.slice(-3), { id: `${Date.now()}`, from: "me", files, time }]);
  }

  function release(files?: ShelfFile[]) {
    const current = dragRef.current;
    if (!current) return;
    const subject = files ?? current.files;
    const landing = orbitPick(current.x, current.y, orbitTop, toolsFor(subject));
    const open = Math.max(proximity(current.x, current.y), landing.inside ? 1 : 0) > 0.6;
    const target = open ? landing.target : null;
    if (target) {
      setDrag({
        ...current,
        phase: "drop",
        target,
        to: [{ x: NOTCH_X, y: orbitTop + ORBIT_D / 2 }],
      });
      window.setTimeout(() => {
        deliver(subject, target);
        setDrag(null);
      }, 300);
    } else if (current.external) {
      setDrag(null);
    } else {
      setDrag({ ...current, phase: "return" });
      window.setTimeout(() => setDrag(null), 520);
    }
  }

  /** Where files pulled out of the Shelf end up: the chat, back on the notch, or the desktop. */
  function releaseShelf() {
    const current = dragRef.current;
    if (!current) return;
    const ids = current.files.map((file) => file.id);
    const keep = () => {
      setShelf((list) => {
        const rest = list.filter((file) => !ids.includes(file.id));
        if (!rest.length) removeActivity("shelf");
        return rest;
      });
    };
    const overWindow = frontRef.current === "whatsapp" && inside(WIN, current.x, current.y);
    const nearNotch = current.y < 80 && Math.abs(current.x - NOTCH_X) < 170;
    if (overWindow && inside(chatZone(WIN), current.x, current.y)) {
      const zone = chatZone(WIN);
      setDrag({
        ...current,
        phase: "drop",
        to: [{ x: zone.x + zone.w - 90, y: zone.y + zone.h - 90 }],
      });
      window.setTimeout(() => {
        keep();
        postToChat(current.files);
        setDrag(null);
      }, 300);
    } else if (nearNotch || overWindow) {
      setDrag({ ...current, phase: "drop", to: [{ x: NOTCH_X, y: 14 }] });
      window.setTimeout(() => setDrag(null), 300);
    } else {
      // Set them down on the desktop in a neat row where they were dropped.
      const to = current.files.map((_, index) => ({
        x: Math.max(
          60,
          Math.min(SCREEN_W - 60, current.x + (index - (current.files.length - 1) / 2) * 88),
        ),
        y: Math.max(70, Math.min(SCREEN_H - 100, current.y)),
      }));
      setDrag({ ...current, phase: "place", to });
      window.setTimeout(() => {
        keep();
        setDesk((list) => [
          ...list.filter((file) => !ids.includes(file.id)),
          ...current.files
            .filter((file) => !file.external)
            .map((file, index) => ({ ...file, ...to[index] })),
        ]);
        setDrag(null);
      }, 420);
    }
  }

  function pullShelf(event: ReactPointerEvent<HTMLElement>, ids?: string[]) {
    if (event.button !== 0 || dragRef.current || !shelf.length) return;
    event.stopPropagation();
    touched.current = true;
    const start = canvasPoint(event);
    // Newest first, so the file you see on top is the one in your hand.
    const files = ids ? shelf.filter((file) => ids.includes(file.id)) : [...shelf].reverse();
    let started = false;
    const move = (e: PointerEvent) => {
      const point = canvasPoint(e);
      if (!started) {
        if (Math.hypot(point.x - start.x, point.y - start.y) < 5) return;
        started = true;
        suppressClick.current = true;
        setExpanded(null);
      }
      setDrag({ files, x: point.x, y: point.y, phase: "drag", target: null, from: "shelf" });
    };
    const up = () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      window.removeEventListener("pointercancel", up);
      if (started) releaseShelf();
      window.setTimeout(() => (suppressClick.current = false), 0);
    };
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
    window.addEventListener("pointercancel", up);
  }

  function grab(file: ShelfFile, event: ReactPointerEvent<HTMLButtonElement>) {
    if (event.button !== 0 || dragRef.current) return;
    event.preventDefault();
    event.stopPropagation();
    touched.current = true;
    // Finder rules: Shift or Command adds to the selection; dragging a selected file takes them all.
    const additive = event.shiftKey || event.metaKey;
    const group = additive
      ? selected.includes(file.id)
        ? selected.filter((id) => id !== file.id)
        : [...selected, file.id]
      : selected.includes(file.id)
        ? selected
        : [file.id];
    setSelected(group);
    if (!group.includes(file.id)) return;
    const files = [file, ...desk.filter((item) => group.includes(item.id) && item.id !== file.id)];
    const handle = event.currentTarget;
    handle.setPointerCapture(event.pointerId);
    const start = canvasPoint(event);
    grabOffset.current = { dx: file.x - start.x, dy: file.y - start.y };
    let started = false;
    let finished = false;
    const move = (e: PointerEvent) => {
      const point = canvasPoint(e);
      if (!started && Math.hypot(point.x - start.x, point.y - start.y) < 4) return;
      started = true;
      const current = dragRef.current;
      if (current && current.phase !== "drag") return;
      setDrag({
        files,
        x: point.x + grabOffset.current.dx,
        y: point.y + grabOffset.current.dy,
        phase: "drag",
        target: null,
        from: "desk",
      });
    };
    const up = () => {
      if (finished) return;
      finished = true;
      handle.removeEventListener("pointermove", move);
      handle.removeEventListener("pointerup", up);
      handle.removeEventListener("pointercancel", up);
      handle.removeEventListener("lostpointercapture", up);
      if (started) release();
      else if (!additive) setSelected([file.id]);
    };
    handle.addEventListener("pointermove", move);
    handle.addEventListener("pointerup", up);
    handle.addEventListener("pointercancel", up);
    // Released outside the window (or the preview frame): end the drag anyway.
    handle.addEventListener("lostpointercapture", up);
  }

  /** Rubber-band selection on the empty desktop. */
  function marquee(event: ReactPointerEvent<HTMLDivElement>) {
    const target = event.target as HTMLElement;
    if (event.button !== 0 || dragRef.current) return;
    if (target !== event.currentTarget && !target.classList.contains("wall")) return;
    event.preventDefault();
    const element = event.currentTarget;
    const start = canvasPoint(event);
    const base = event.shiftKey || event.metaKey ? selected : [];
    setSelected(base);
    element.setPointerCapture(event.pointerId);
    const move = (e: PointerEvent) => {
      const point = canvasPoint(e);
      const box = {
        x: Math.min(start.x, point.x),
        y: Math.min(start.y, point.y),
        w: Math.abs(point.x - start.x),
        h: Math.abs(point.y - start.y),
      };
      setBand(box);
      // A file is caught as soon as the band touches its icon.
      const hit = desk.filter(
        (file) =>
          file.x + 32 > box.x &&
          file.x - 32 < box.x + box.w &&
          file.y + 34 > box.y &&
          file.y - 26 < box.y + box.h,
      );
      setSelected([...new Set([...base, ...hit.map((file) => file.id)])]);
    };
    const up = () => {
      element.removeEventListener("pointermove", move);
      element.removeEventListener("pointerup", up);
      element.removeEventListener("pointercancel", up);
      setBand(null);
    };
    element.addEventListener("pointermove", move);
    element.addEventListener("pointerup", up);
    element.addEventListener("pointercancel", up);
  }

  function switchApp(app: AppId) {
    touched.current = true;
    setFront((current) => (current === app && app === "whatsapp" ? "finder" : app));
    setSelected([]);
  }

  // Real files dragged in from the visitor's own computer.
  const screen: ScreenProps = {
    ref: screenRef,
    onPointerMove(event) {
      if (orbitFiles) setAim(canvasPoint(event));
    },
    onPointerDown(event) {
      if (!orbitFiles) {
        marquee(event);
        return;
      }
      const at = canvasPoint(event);
      if (!orbitPick(at.x, at.y, orbitTop, toolsFor(orbitFiles)).inside) closeOrbit();
    },
    onDragOver(event) {
      if (!event.dataTransfer.types.includes("Files")) return;
      event.preventDefault();
      event.dataTransfer.dropEffect = "copy";
      const point = canvasPoint(event);
      const current = dragRef.current;
      if (current && !current.external) return;
      if (current?.phase === "drop") return;
      touched.current = true;
      setDrag({
        // Types and count are readable during the drag, so Orbit can show the right tools.
        files: [...event.dataTransfer.items].slice(0, 6).map((item, index) => ({
          id: `incoming-${index}`,
          name: "",
          kind: kindFromType(item.type),
          x: 0,
          y: 0,
        })),
        x: point.x,
        y: point.y,
        phase: "drag",
        target: null,
        from: "os",
        external: true,
      });
    },
    onDragLeave(event) {
      if (screenRef.current?.contains(event.relatedTarget as Node)) return;
      if (dragRef.current?.external && dragRef.current.phase === "drag") setDrag(null);
    },
    onDrop(event) {
      event.preventDefault();
      const files = [...event.dataTransfer.files].slice(0, 6).map(fromFile);
      const at = canvasPoint(event);
      if (files.length && frontRef.current === "whatsapp" && inside(chatZone(WIN), at.x, at.y)) {
        postToChat(files);
        setDrag(null);
      } else if (files.length) release(files);
      else setDrag(null);
    },
  };

  function toggleActivity(id: ActivityId) {
    touched.current = true;
    if (active.includes(id)) {
      removeActivity(id);
      return;
    }
    setNow(Date.now());
    setExpanded(null);
    if (id === "music") startMusic();
    if (id === "timer") {
      setTimerTotal(TIMER_MS);
      setTimer({ until: Date.now() + TIMER_MS, left: TIMER_MS, paused: false });
      addActivity("timer");
    }
    if (id === "call") startCall(call.provider);
    if (id === "video") {
      setVideo((v) => ({ ...v, since: Date.now(), playing: true }));
      addActivity("video");
    }
  }

  function closeOrbit() {
    setOrbitFiles(null);
    setAim(null);
  }

  function runTool(id: string) {
    if (!orbitFiles) return;
    deliver(orbitFiles, id);
    closeOrbit();
  }

  // Finished downloads leave the list and land on the Shelf.
  useEffect(() => {
    const done = snap.downloads.filter((item) => item.progress >= 1);
    if (!done.length) return;
    setDownloads((list) => {
      const rest = list.filter((item) => !done.some((d) => d.id === item.id));
      if (!rest.length) removeActivity("download");
      return rest;
    });
    setShelf((list) => [
      ...list,
      ...done.map((item) => ({
        id: `dl-${item.id}`,
        name: item.name,
        kind: item.kind,
        x: SCREEN_W - 180,
        y: 300,
      })),
    ]);
    addActivity("shelf");
    setLastDownload({ name: done[0].name, kind: done[0].kind });
    showAlert("downloaded");
  }, [now]);

  // A notification stays ~6.5 s, longer while you hover it, and forever while you reply.
  useEffect(() => {
    if (!visibleNotes.length || replying) return;
    const id = visibleNotes[0].id;
    let timer = 0;
    const check = () => {
      if (islandRef.current?.matches(":hover")) timer = window.setTimeout(check, 1500);
      else setNotes((list) => list.filter((note) => note.id !== id));
    };
    timer = window.setTimeout(check, 6500);
    return () => window.clearTimeout(timer);
  }, [visibleNotes[0]?.id, replying]);

  // ⌘⇧V (Ctrl+Shift+V on Windows) opens the clipboard.
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (!(event.metaKey || event.ctrlKey) || !event.shiftKey || event.key.toLowerCase() !== "v")
        return;
      event.preventDefault();
      touched.current = true;
      setClipOpen((open) => !open);
    };
    document.addEventListener("keydown", onKeyDown);
    return () => document.removeEventListener("keydown", onKeyDown);
  }, []);

  // A session ends on its own: the bell, then everything that was held comes through.
  useEffect(() => {
    if (!session || session.paused || now < session.until) return;
    setSession(null);
    removeActivity("session");
    showAlert("timerDone");
  }, [now]);

  function notify(app: NoteApp) {
    touched.current = true;
    setNotes((list) => [...list, { ...noteSamples[app], id: `${app}-${Date.now()}` }]);
  }

  function screenshot() {
    touched.current = true;
    setFlash((value) => value + 1);
    window.setTimeout(() => {
      const pos = `${Math.round(20 + Math.random() * 60)}% ${Math.round(20 + Math.random() * 50)}%`;
      setClips((list) => [
        {
          id: `shot-${Date.now()}`,
          kind: "image",
          value: WALL,
          pos,
          source: "Screenshot",
          time: "now",
        },
        ...list,
      ]);
      setClipOpen(false);
      showAlert("screenshot");
    }, 260);
  }

  function startDownloads() {
    touched.current = true;
    const at = Date.now();
    setDownloads((list) => [
      ...list,
      {
        id: `ep-${at}`,
        name: "Frieren S1E04.mkv",
        kind: "video",
        size: 1240,
        paused: false,
        at: 0,
        since: at,
        duration: 16000,
      },
      {
        id: `pdf-${at}`,
        name: "Lecture 07 Notes.pdf",
        kind: "pdf",
        size: 18,
        paused: false,
        at: 0,
        since: at,
        duration: 7000,
      },
    ]);
    setNow(at);
    addActivity("download");
  }

  /* ---------- Miniplayer ---------- */

  const miniTop = platform === "mac" ? BAR + 10 : 10;
  const miniBottom = platform === "mac" ? SCREEN_H - 66 : SCREEN_H - 56;
  /** Magnetic edges: near an edge, it settles against it. */
  function snapMini(m: Mini) {
    const h = (m.w * 9) / 16;
    let x = Math.max(12, Math.min(SCREEN_W - m.w - 12, m.x));
    let y = Math.max(miniTop, Math.min(miniBottom - h, m.y));
    if (x < 90) x = 12;
    if (SCREEN_W - (x + m.w) < 90) x = SCREEN_W - m.w - 12;
    if (y - miniTop < 70) y = miniTop;
    if (miniBottom - (y + h) < 70) y = miniBottom - h;
    return { ...m, x, y, held: false };
  }
  function popOut() {
    touched.current = true;
    if (!active.includes("video")) {
      setVideo((v) => ({ ...v, since: Date.now(), playing: true }));
      addActivity("video");
    }
    // The card hands the video over: close it in the notch, and unpin it if it was torn off.
    setExpanded(null);
    setPinned((p) => (p?.id === "video" ? null : p));
    setMini(snapMini({ x: SCREEN_W, y: SCREEN_H, w: 360, bare: false, held: false }));
  }
  function dragMini(event: ReactPointerEvent<HTMLElement>, resize?: Corner) {
    if (event.button !== 0 || !miniRef.current) return;
    if (!resize && (event.target as Element).closest("button, [role=slider], .mini-grip")) return;
    event.preventDefault();
    event.stopPropagation();
    const start = canvasPoint(event);
    const from = miniRef.current;
    const move = (e: PointerEvent) => {
      const point = canvasPoint(e);
      const dx = point.x - start.x;
      const dy = point.y - start.y;
      if (!resize) return setMini({ ...from, x: from.x + dx, y: from.y + dy, held: true });
      // 16:9 stays locked. Width follows whichever axis you pulled further.
      const fromW = resize.includes("r")
        ? from.w + dx
        : resize.includes("l")
          ? from.w - dx
          : from.w;
      const fromH = resize.includes("b")
        ? from.w + (dy * 16) / 9
        : resize.includes("t")
          ? from.w - (dy * 16) / 9
          : from.w;
      const raw = Math.abs(fromW - from.w) > Math.abs(fromH - from.w) ? fromW : fromH;
      setMini(sizeMini(from, rubber(raw, MINI_MIN, MINI_MAX), resize, true));
    };
    const up = () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      window.removeEventListener("pointercancel", up);
      setMini((m) => (m ? settleMini(m, resize) : m));
    };
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
    window.addEventListener("pointercancel", up);
  }
  /** Resize keeping the opposite side (or, for edges, the centre line) where it is. */
  function sizeMini(from: Mini, w: number, anchor: Corner | "c", sizing: boolean): Mini {
    const h = (w * 9) / 16;
    const fh = (from.w * 9) / 16;
    const x = anchor.includes("l")
      ? from.x + from.w - w
      : anchor.includes("r")
        ? from.x
        : from.x + (from.w - w) / 2;
    const y = anchor.includes("t")
      ? from.y + fh - h
      : anchor.includes("b")
        ? from.y
        : from.y + (fh - h) / 2;
    return { ...from, w, x, y, held: sizing, sizing };
  }
  /** On release: clamp, settle onto Small / Medium / Large if close, then onto an edge if close. */
  function settleMini(m: Mini, anchor: Corner | "c" = "c") {
    let w = Math.max(MINI_MIN, Math.min(MINI_MAX, m.w));
    const near = MINI_STOPS.find(([stop]) => Math.abs(stop - w) < 24);
    if (near) w = near[0];
    return snapMini(sizeMini(m, w, anchor, false));
  }
  const rubber = (value: number, low: number, high: number) =>
    value < low ? low - (low - value) * 0.25 : value > high ? high + (value - high) * 0.25 : value;
  const pinchEnd = useRef(0);
  function pinchMini(delta: number) {
    setMini((m) => (m ? sizeMini(m, rubber(m.w + delta, MINI_MIN, MINI_MAX), "c", true) : m));
    window.clearTimeout(pinchEnd.current);
    pinchEnd.current = window.setTimeout(() => setMini((m) => (m ? settleMini(m) : m)), 220);
  }
  /** Double-click steps through Small, Medium and Large. */
  function enlargeMini() {
    setMini((m) => {
      if (!m) return m;
      const next = MINI_STOPS.find(([w]) => w > m.w + 2)?.[0] ?? MINI_STOPS[0][0];
      return snapMini(sizeMini(m, next, "c", false));
    });
  }

  /** The video card in the notch: drag an edge or bottom corner; it stays centred under the notch. */
  function resizeVideo(event: ReactPointerEvent<HTMLElement>, edge: Edge) {
    if (event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    touched.current = true;
    const start = canvasPoint(event);
    const from = videoW;
    const move = (e: PointerEvent) => {
      const point = canvasPoint(e);
      const dx = point.x - start.x;
      const dy = point.y - start.y;
      const byWidth = edge.includes("l")
        ? from - dx * 2
        : edge.includes("r")
          ? from + dx * 2
          : from;
      // Height and width are tied through the frame's shape: 1 pt taller is ~2.6 pt wider.
      const byHeight = edge.includes("b") ? from + (dy * 412) / 160 : from;
      const w = Math.abs(byWidth - from) > Math.abs(byHeight - from) ? byWidth : byHeight;
      setVideoW(rubber(w, VIDEO_MIN, VIDEO_MAX));
    };
    const up = () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      window.removeEventListener("pointercancel", up);
      setVideoW((w) => {
        const clamped = Math.max(VIDEO_MIN, Math.min(VIDEO_MAX, w));
        return VIDEO_STOPS.find((stop) => Math.abs(stop - clamped) < 20) ?? Math.round(clamped);
      });
    };
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
    window.addEventListener("pointercancel", up);
  }

  // ⌃⇧ over a file opens Orbit without dragging, like Capricorn.
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape" && orbitFiles) closeOrbit();
      const hovered = hoveredFile.current;
      if (!event.ctrlKey || !event.shiftKey || !hovered || dragRef.current) return;
      if (event.key !== "Control" && event.key !== "Shift") return;
      touched.current = true;
      setExpanded(null);
      // Over a selected file, Orbit takes the whole selection.
      setOrbitFiles(
        selected.includes(hovered.id)
          ? [
              hovered,
              ...desk.filter((file) => selected.includes(file.id) && file.id !== hovered.id),
            ]
          : [hovered],
      );
    };
    document.addEventListener("keydown", onKeyDown);
    return () => document.removeEventListener("keydown", onKeyDown);
  }, [orbitFiles, selected, desk]);

  function resizeCall(event: ReactPointerEvent<HTMLElement>, edge: Edge) {
    if (event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    touched.current = true;
    const start = canvasPoint(event);
    const [fw, fh] = callShape(callSizeRef.current);
    const card = (event.currentTarget.closest(".island") as HTMLElement).getBoundingClientRect();
    const corner = canvasPoint({ clientX: card.left + card.width / 2, clientY: card.top });
    const move = (e: PointerEvent) => {
      const point = canvasPoint(e);
      const dx = point.x - start.x;
      const dy = point.y - start.y;
      // Centred cards grow from both sides, so each side moves by the full pointer delta.
      const w = Math.max(
        200,
        edge.includes("l") ? fw - dx * 2 : edge.includes("r") ? fw + dx * 2 : fw,
      );
      const h = Math.max(90, edge.includes("b") ? fh + dy : fh);
      // The card snaps to the nearest designed layout; a faint outline follows your hand.
      setResizeGhost({ x: corner.x, y: corner.y, w, h: h - 20 });
      setCallSize(nearestCall(w, h));
    };
    // Layout changes remount the handle, so listen on the window, not the element.
    const up = () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      window.removeEventListener("pointercancel", up);
      setResizeGhost(null);
    };
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
    window.addEventListener("pointercancel", up);
  }

  function startCall(provider: ProviderId) {
    touched.current = true;
    if (active.includes("call") && call.provider === provider) {
      removeActivity("call");
      return;
    }
    setNow(Date.now());
    setExpanded(null);
    setCall({
      provider,
      phase: "ringing",
      startedAt: 0,
      muted: false,
      camera: true,
      sharing: false,
    });
    addActivity("call");
  }

  function grabCard(event: ReactPointerEvent<HTMLDivElement>, mode: "notch" | "pin") {
    if (event.button !== 0 || (event.target as Element).closest("button, [role=slider]")) return;
    const id = mode === "pin" ? pinned?.id : view.kind === "expanded" ? view.id : undefined;
    if (!id) return;
    event.preventDefault();
    touched.current = true;
    const handle = event.currentTarget;
    handle.setPointerCapture(event.pointerId);
    const start = canvasPoint(event);
    let latest = { dx: 0, dy: 0 };
    const move = (e: PointerEvent) => {
      const point = canvasPoint(e);
      latest = { dx: point.x - start.x, dy: point.y - start.y };
      setTear({ id, mode, ...latest });
    };
    const up = () => {
      handle.removeEventListener("pointermove", move);
      handle.removeEventListener("pointerup", up);
      handle.removeEventListener("pointercancel", up);
      settleCard(id, mode, latest, handle);
    };
    handle.addEventListener("pointermove", move);
    handle.addEventListener("pointerup", up);
    handle.addEventListener("pointercancel", up);
  }

  function settleCard(
    id: ActivityId,
    mode: "notch" | "pin",
    d: { dx: number; dy: number },
    handle: HTMLElement,
  ) {
    setTear(null);
    // Hand off at exactly where the card is drawn, so the swap is invisible.
    const box = handle.getBoundingClientRect();
    const at = canvasPoint({ clientX: box.left + box.width / 2, clientY: box.top });
    const x = Math.max(70, Math.min(SCREEN_W - 70, at.x));
    const y = Math.max(32, Math.min(SCREEN_H - 80, at.y));
    const jump = (pinned?.jump ?? 0) + 1;
    if (mode === "notch") {
      if (d.dy > TEAR_Y || Math.abs(d.dx) > TEAR_X) {
        setPinned({ id, x, y, jump });
        setExpanded(null);
        setNotchJump((value) => value + 1);
      }
      return;
    }
    // Judge intent from where the pointer took it, not the spring-lagged position.
    const aimX = (pinned?.x ?? at.x) + d.dx;
    const aimY = (pinned?.y ?? at.y) + d.dy;
    if (aimY < 74 && Math.abs(aimX - NOTCH_X) < 180) {
      // Dock: dropped back on the notch.
      setPinned(null);
      addActivity(id);
      setExpanded(id);
    } else if (d.dx || d.dy) {
      setPinned({ id, x, y, jump });
    }
  }

  function triggerAlert(id: AlertId) {
    touched.current = true;
    if (id === "focus") setFocusOn((on) => !on);
    showAlert(id);
  }

  const actions: Actions = {
    expand(id) {
      // A pull-down from the compact Shelf also ends in a click; that one shouldn't expand.
      if (suppressClick.current) return;
      touched.current = true;
      restoreFocus.current = true;
      setExpanded(id);
    },
    openBubble(id) {
      touched.current = true;
      restoreFocus.current = true;
      addActivity(id);
      setExpanded(id);
    },
    togglePlay() {
      setMusic((m) =>
        m.playing
          ? { ...m, offset: m.offset + (Date.now() - m.since) / 1000, playing: false }
          : { ...m, since: Date.now(), playing: true },
      );
    },
    skip(direction) {
      setMusic((m) => {
        const index =
          direction === -1 && position > 3
            ? m.index
            : (m.index + direction + tracks.length) % tracks.length;
        return { ...m, index, offset: 0, since: Date.now() };
      });
    },
    toggleTimer() {
      setTimer((t) =>
        t.paused
          ? { ...t, until: Date.now() + t.left, paused: false }
          : { ...t, left: Math.max(0, t.until - Date.now()), paused: true },
      );
    },
    cancelTimer() {
      removeActivity("timer");
    },
    accept() {
      restoreFocus.current = true;
      setCall((c) => ({ ...c, phase: "live", startedAt: Date.now() }));
      setNow(Date.now());
      setExpanded(null);
    },
    endCall() {
      // Hanging up mirrors answering: the time and badge fly into a short "Call ended" pill.
      setEnded({
        provider: call.provider,
        seconds: callSeconds,
        declined: call.phase === "ringing",
      });
      removeActivity("call");
      showAlert("callEnded");
    },
    toggleMute() {
      setCall((c) => ({ ...c, muted: !c.muted }));
    },
    toggleCamera() {
      setCall((c) => ({ ...c, camera: !c.camera }));
    },
    runTool,
    pullShelf,
    seek(fraction) {
      setMusic((m) => ({ ...m, offset: fraction * track.length, since: Date.now() }));
      setNow(Date.now());
    },
    toggleLike() {
      setMusic((m) => ({ ...m, liked: !m.liked }));
    },
    toggleOutput() {
      setMusic((m) => ({ ...m, output: (m.output + 1) % outputs.length }));
    },
    resizeCall,
    resizeVideo,
    toggleVideo() {
      setVideo((v) =>
        v.playing
          ? { ...v, offset: videoPosition, playing: false }
          : { ...v, since: Date.now(), playing: true },
      );
    },
    seekVideo(fraction) {
      setVideo((v) => ({ ...v, offset: fraction * VIDEO.length, since: Date.now() }));
      setNow(Date.now());
    },
    skipVideo(seconds) {
      setVideo((v) => ({
        ...v,
        offset: Math.max(0, Math.min(VIDEO.length, videoPosition + seconds)),
        since: Date.now(),
      }));
      setNow(Date.now());
    },
    toggleShare() {
      setCall((c) => ({ ...c, sharing: !c.sharing }));
    },
    clearShelf() {
      shelf.forEach((file) => file.thumb?.startsWith("blob:") && URL.revokeObjectURL(file.thumb));
      setDesk((list) => [...list, ...shelf.filter((file) => !file.external)]);
      setShelf([]);
      removeActivity("shelf");
    },
    shareTo(option) {
      const files = shareFiles ?? [];
      setShareFiles(null);
      if (!files.length) return;
      if (option === "link") {
        setToolRun({ tool: tools.share, files });
        showAlert("tool");
      } else deliver(files, option);
    },
    closeShare() {
      setShareFiles(null);
    },
    replyNote() {
      setReplying(true);
    },
    cancelReply() {
      setReplying(false);
    },
    sendReply() {
      const note = visibleRef.current[0];
      if (!note) return;
      setReplyTo({ app: note.app, from: note.from });
      setReplying(false);
      setNotes((list) => list.filter((item) => item.id !== note.id));
      showAlert("replySent");
    },
    dismissNote() {
      setReplying(false);
      const first = visibleRef.current[0];
      setNotes((list) => list.filter((item) => item.id !== first?.id));
    },
    copyClip(id) {
      const clip = clips.find((item) => item.id === id);
      if (!clip) return;
      if (clip.kind !== "image") navigator.clipboard?.writeText(clip.value).catch(() => {});
      setClips((list) => [clip, ...list.filter((item) => item.id !== id)]);
      setCopied(clip);
      setClipOpen(false);
      showAlert("copied");
    },
    deleteClip(id) {
      setClips((list) => list.filter((item) => item.id !== id));
    },
    clearClips() {
      setClips([]);
    },
    clipToOrbit(id) {
      const clip = clips.find((item) => item.id === id);
      if (!clip) return;
      setClipOpen(false);
      setOrbitFiles([
        { id: clip.id, name: "Screenshot.png", kind: "image", thumb: clip.value, x: 0, y: 0 },
      ]);
    },
    popOut,
    toggleDownload(id) {
      setDownloads((list) =>
        list.map((item) => {
          if (item.id !== id) return item;
          const progress = item.paused
            ? item.at
            : Math.min(1, item.at + (Date.now() - item.since) / item.duration);
          return { ...item, paused: !item.paused, at: progress, since: Date.now() };
        }),
      );
    },
    cancelDownload(id) {
      setDownloads((list) => {
        const rest = list.filter((item) => item.id !== id);
        if (!rest.length) removeActivity("download");
        return rest;
      });
    },
    stackTab(tab) {
      setStackTabState(tab);
    },
    toggleTask(id) {
      setTasks((list) =>
        list.map((task) => (task.id === id ? { ...task, done: !task.done } : task)),
      );
    },
    addItem(text) {
      const id = `${Date.now()}`;
      if (stackTab === "tasks") setTasks((list) => [{ id, text, done: false }, ...list]);
      else setIdeas((list) => [{ id, text }, ...list]);
    },
    removeIdea(id) {
      setIdeas((list) => list.filter((idea) => idea.id !== id));
    },
    startSession(mode) {
      // The demo runs sessions at 1 s per minute so you can watch one finish.
      const length = sessionModes[mode].minutes * 1000;
      setSession({ mode, until: Date.now() + length, left: length, length, paused: false });
      setStackOpen(false);
      setNow(Date.now());
      addActivity("session");
    },
    toggleSession() {
      setSession((s) =>
        !s
          ? s
          : s.paused
            ? { ...s, paused: false, until: Date.now() + s.left }
            : { ...s, paused: true, left: Math.max(0, s.until - Date.now()) },
      );
    },
    stopSession() {
      setSession(null);
      removeActivity("session");
    },
    setLevel(kind, level) {
      setLevels((l) => ({ ...l, [kind]: Math.round(level * 64) / 64 }));
      setHud({ kind, at: Date.now() });
    },
    togglePrivacy(what) {
      setPrivacy((p) => {
        if (!p) return p;
        const next = { ...p, [what]: !p[what] };
        if (!next.camera && !next.mic) {
          window.setTimeout(() => {
            removeActivity("privacy");
            setPrivacy(undefined);
            showToast({
              glyph: "videoOff",
              color: tint.green,
              text: "Cut off",
              detail: `${providers[p.app].name} can't see or hear you`,
            });
          }, 350);
        }
        return next;
      });
    },
    toggleLyrics() {
      setLyrics((on) => !on);
    },
    runCommand(text) {
      const result = parseCommand(text);
      setCommandOpen(false);
      if (result.kind === "calc" || result.kind === "unit") {
        navigator.clipboard?.writeText(String(result.value)).catch(() => {});
        showToast({
          glyph: "clipboard",
          color: result.color,
          text: String(result.value),
          detail: "Copied",
        });
      } else if (result.kind === "timer") {
        const ms = Number(result.value) * 1000;
        setTimerTotal(ms);
        setTimer({ until: Date.now() + ms, left: ms, paused: false });
        setNow(Date.now());
        addActivity("timer");
      } else if (result.kind === "task") {
        setTasks((list) => [
          { id: `${Date.now()}`, text: String(result.value), done: false },
          ...list,
        ]);
        showToast({
          glyph: "check",
          color: tint.indigo,
          text: "Task added",
          detail: String(result.value),
        });
      } else if (result.kind === "session") {
        const mode = result.value as SessionMode;
        const length = sessionModes[mode].minutes * 1000;
        setSession({ mode, until: Date.now() + length, left: length, length, paused: false });
        setNow(Date.now());
        addActivity("session");
      }
    },
    toggleRecord() {
      setRecord((r) =>
        !r
          ? r
          : r.paused
            ? { ...r, paused: false, since: Date.now() }
            : { ...r, paused: true, total: r.total + Date.now() - r.since },
      );
    },
    stopRecord() {
      setRecord(null);
      removeActivity("record");
      setShelf((list) => [
        ...list,
        {
          id: `rec-${Date.now()}`,
          name: "Screen Recording 9.41.mov",
          kind: "video",
          x: SCREEN_W - 180,
          y: 300,
        },
      ]);
      addActivity("shelf");
      showToast({ glyph: "video", color: tint.red, text: "Recording saved", detail: "On Shelf" });
    },
  };

  const chatHot =
    drag?.phase === "drag" && front === "whatsapp" && inside(chatZone(WIN), drag.x, drag.y)
      ? drag.files.length
      : 0;
  const hint =
    drag?.from === "shelf"
      ? chatHot
        ? `Let go to send ${chatHot > 1 ? `${chatHot} items` : "it"} to Maya.`
        : "Drop into a chat to send, anywhere on the desktop to put them down, or back on the notch to keep them."
      : drag && drag.files.length > 1 && view.kind !== "drop"
        ? `Carrying ${drag.files.length} files. Bring them to the notch.`
        : tear
          ? tear.mode === "notch"
            ? "Keep pulling to tear the card free of the notch."
            : "Drop it anywhere, or back on the notch to dock it."
          : pinned && view.kind !== "drop"
            ? "Pinned. Drag the card anywhere, or back to the notch to dock it."
            : view.kind === "drop"
              ? "Move around the dial to pick a tool, or drop in the middle to keep it on the Shelf."
              : view.kind === "idle"
                ? "Pick an activity below and watch the island respond."
                : view.kind === "alert"
                  ? "Alerts appear for a moment, then the island settles back."
                  : view.kind === "expanded"
                    ? ringing
                      ? "Answer or decline right from the island."
                      : view.id === "call"
                        ? "Drag any edge or corner to resize. The layout follows: a row, a stage, then a grid."
                        : "Click outside to close it, or drag the card away from the notch to pin it anywhere."
                    : view.kind === "compact" && view.bubble
                      ? "With more than one activity, the newest stays in the island and the next moves into a bubble. Click either to expand it."
                      : "Click the island to expand it. Start a second activity to see it split.";

  const island = (
    <Island
      ref={islandRef}
      anchor={platform === "mac" ? "notch" : "float"}
      view={view}
      snap={snap}
      actions={actions}
      top={14}
      jumpKey={notchJump}
      offset={tear?.mode === "notch" ? tear : undefined}
      onGrab={view.kind === "expanded" ? (event) => grabCard(event, "notch") : undefined}
    />
  );
  const pinnedCard = pinned && !(pinned.id === "video" && mini) && (
    <Island
      anchor="float"
      view={{
        kind: "expanded",
        id: pinned.id,
        variant:
          pinned.id === "call" ? (call.phase === "ringing" ? "ringing" : sizeVariant) : undefined,
      }}
      snap={snap}
      actions={actions}
      top={pinned.y}
      left={pinned.x}
      pinned
      jumpKey={pinned.jump}
      offset={tear?.mode === "pin" ? tear : undefined}
      onGrab={(event) => grabCard(event, "pin")}
    />
  );

  const ghost = drag && !drag.external ? drag : null;
  const desktop = (
    <>
      <DesktopFiles
        files={desk}
        dragging={ghost?.from === "desk" ? ghost.files.map((file) => file.id) : []}
        selected={selected}
        onGrab={grab}
        onHover={(file) => (hoveredFile.current = file)}
      />
      {band && (
        <span
          className="marquee"
          style={{ left: band.x, top: band.y, width: band.w, height: band.h }}
          aria-hidden="true"
        />
      )}
      <ChatWindow
        open={front === "whatsapp"}
        hot={chatHot}
        messages={messages}
        platform={platform}
      />
      {platform === "mac" && <Dock front={front} onSwitch={switchApp} />}
      {mini && (
        <MiniPlayer
          mini={mini}
          snap={snap}
          actions={actions}
          onMove={(event) => dragMini(event)}
          onResize={(event, corner) => dragMini(event, corner)}
          onPinch={pinchMini}
          onEnlarge={enlargeMini}
          onBare={() => setMini((m) => (m ? { ...m, bare: !m.bare } : m))}
          onReturn={() => {
            setMini(null);
            setExpanded("video");
          }}
          onClose={() => {
            setMini(null);
            removeActivity("video");
          }}
        />
      )}
      {flash > 0 && <span key={flash} className="shutter" aria-hidden="true" />}
      {pinnedCard}
      {island}
      {resizeGhost && (
        <span
          className="resize-ghost"
          style={{
            left: resizeGhost.x,
            top: resizeGhost.y,
            width: resizeGhost.w,
            height: resizeGhost.h,
          }}
          aria-hidden="true"
        />
      )}
      {ghost && (
        <DragStack
          files={ghost.files}
          x={ghost.x}
          y={ghost.y}
          phase={ghost.phase}
          to={ghost.to}
          badge={view.kind !== "drop" || pull < 0.6}
          scale={
            ghost.phase === "drop"
              ? 0.2
              : ghost.phase === "drag"
                ? chatHot
                  ? 0.9
                  : 1.08 - pull * 0.4
                : 1
          }
        />
      )}
    </>
  );
  const taskbarApps = (
    <div className="tb-switch">
      <button
        type="button"
        className="tb-app"
        aria-label="Switch to WhatsApp"
        aria-pressed={front === "whatsapp"}
        onClick={() => switchApp("whatsapp")}
      >
        <AppIcon id="whatsapp" size={22} />
      </button>
    </div>
  );

  const liveChips: { id: ActivityId; label: string; icon: ReactNode }[] = [
    {
      id: "music",
      label: "Now Playing",
      icon: <img className="chip-art" src={track.art} alt="" width={16} height={16} />,
    },
    { id: "timer", label: "Timer", icon: <Glyph name="timer" size={16} color={tint.orange} /> },
    {
      id: "video",
      label: "Video",
      icon: <span className="chip-video" style={videoFrame(0.4)} />,
    },
  ];
  const alertChips: { id: AlertId; label: string; icon: ReactNode }[] = [
    { id: "airpods", label: "AirPods", icon: <Glyph name="airpods" size={15} /> },
    { id: "charging", label: "Charging", icon: <Glyph name="bolt" size={15} color={tint.green} /> },
    { id: "focus", label: "Focus", icon: <Glyph name="moon" size={14} color={tint.indigo} /> },
  ];

  return (
    <section className="board-section prototype" id="prototype" aria-labelledby="hero-title">
      <header className="board-head">
        <h2 id="hero-title">Prototype</h2>
        <p>
          Live. Click the island, start activities, drag files onto the notch, pull cards off it.
        </p>
      </header>

      <div className="demo" id="demo">
        <div className="demo-bar">
          <div className="segmented" role="group" aria-label="Device">
            <button
              type="button"
              aria-pressed={platform === "mac"}
              onClick={() => setPlatform("mac")}
            >
              MacBook
            </button>
            <button
              type="button"
              aria-pressed={platform === "windows"}
              onClick={() => setPlatform("windows")}
            >
              Windows PC
            </button>
          </div>
          {!narrow && (
            <button
              type="button"
              className="zoom-button"
              aria-pressed={zoomed}
              onClick={() => setZoomed((on) => !on)}
            >
              <Glyph name="magnifier" size={15} />
              {zoomed ? "Zoom out" : "Take a closer look"}
            </button>
          )}
        </div>

        <Stage
          width={1340}
          visible={narrow ? 680 : zoomed ? 760 : 1340}
          height={narrow ? 260 : zoomed ? 330 : platform === "mac" ? 829 : 857}
          className={narrow || zoomed ? "stage-crop" : ""}
          animated
        >
          {platform === "mac" ? (
            <MacBook screen={screen} app={front === "whatsapp" ? "WhatsApp" : "Finder"}>
              {desktop}
            </MacBook>
          ) : (
            <Monitor screen={screen} apps={taskbarApps}>
              {desktop}
            </Monitor>
          )}
        </Stage>

        <div className="controls">
          <div className="chip-group" role="group" aria-labelledby="live-label">
            <span className="chip-label" id="live-label">
              Live Activities
            </span>
            <div className="chips">
              {liveChips.map((chip) => (
                <button
                  key={chip.id}
                  type="button"
                  className="chip"
                  aria-pressed={active.includes(chip.id)}
                  onClick={() => toggleActivity(chip.id)}
                >
                  {chip.icon}
                  {chip.label}
                </button>
              ))}
            </div>
          </div>
          <div className="chip-group chip-group-wide" role="group" aria-labelledby="call-label">
            <span className="chip-label" id="call-label">
              Incoming calls
            </span>
            <div className="chips">
              {providerIds.map((id) => (
                <button
                  key={id}
                  type="button"
                  className="chip"
                  aria-pressed={active.includes("call") && call.provider === id}
                  onClick={() => startCall(id)}
                >
                  <ProviderBadge id={id} size={16} />
                  {providers[id].name}
                </button>
              ))}
            </div>
          </div>
          <div className="chip-group" role="group" aria-labelledby="note-label">
            <span className="chip-label" id="note-label">
              Notifications
            </span>
            <div className="chips">
              {(Object.keys(noteApps) as NoteApp[]).map((app) => (
                <button key={app} type="button" className="chip" onClick={() => notify(app)}>
                  <AppBadge app={app} size={16} />
                  {noteApps[app].name}
                </button>
              ))}
            </div>
          </div>
          <div className="chip-group" role="group" aria-labelledby="util-label">
            <span className="chip-label" id="util-label">
              Utilities
            </span>
            <div className="chips">
              <button type="button" className="chip" onClick={screenshot}>
                <Glyph name="photo" size={15} />
                Screenshot
              </button>
              <button
                type="button"
                className="chip"
                aria-pressed={clipOpen}
                onClick={() => {
                  touched.current = true;
                  setClipOpen((open) => !open);
                }}
              >
                <Glyph name="clipboard" size={15} />
                Clipboard
              </button>
              <button
                type="button"
                className="chip"
                aria-pressed={stackOpen}
                onClick={() => {
                  touched.current = true;
                  setStackOpen((open) => !open);
                }}
              >
                <Glyph name="check" size={14} color={tint.indigo} />
                Stack
              </button>
              <button
                type="button"
                className="chip"
                aria-pressed={commandOpen}
                onClick={() => {
                  touched.current = true;
                  setCommandOpen((open) => !open);
                }}
              >
                <Glyph name="search" size={14} />
                Command ⌘K
              </button>
            </div>
          </div>
          <div className="chip-group" role="group" aria-labelledby="system-label">
            <span className="chip-label" id="system-label">
              System
            </span>
            <div className="chips">
              {(Object.keys(huds) as HudKind[]).map((kind) => (
                <button key={kind} type="button" className="chip" onClick={() => bumpHud(kind)}>
                  <Glyph name={huds[kind].glyph} size={14} />
                  {kind === "keyboard" ? "Keyboard light" : huds[kind].label}
                </button>
              ))}
              <button
                type="button"
                className="chip"
                aria-pressed={!!privacy}
                onClick={() => {
                  touched.current = true;
                  if (privacy) {
                    setPrivacy(undefined);
                    removeActivity("privacy");
                  } else {
                    setPrivacy({ app: "zoom", camera: true, mic: true });
                    addActivity("privacy");
                  }
                }}
              >
                <span className="privacy-dots">
                  <i className="dot-cam" />
                </span>
                Camera in use
              </button>
              <button
                type="button"
                className="chip"
                aria-pressed={!!record}
                onClick={() => {
                  touched.current = true;
                  if (record) actions.stopRecord();
                  else {
                    setRecord({ since: Date.now(), total: 0, paused: false });
                    setNow(Date.now());
                    addActivity("record");
                  }
                }}
              >
                <span className="rec-dot" />
                Record screen
              </button>
              <button
                type="button"
                className="chip"
                aria-pressed={batteriesOpen}
                onClick={() => setBatteriesOpen((open) => !open)}
              >
                <Glyph name="airpods" size={14} />
                Batteries
              </button>
              <button type="button" className="chip" onClick={startDownloads}>
                <Glyph name="download" size={15} color={tint.blue} />
                Download
              </button>
              <button
                type="button"
                className="chip"
                aria-pressed={!!mini}
                onClick={() => (mini ? setMini(null) : popOut())}
              >
                <Glyph name="pip" size={15} />
                Miniplayer
              </button>
            </div>
          </div>
          <div className="chip-group" role="group" aria-labelledby="alert-label">
            <span className="chip-label" id="alert-label">
              Alerts
            </span>
            <div className="chips">
              {alertChips.map((chip) => (
                <button
                  key={chip.id}
                  type="button"
                  className="chip"
                  aria-pressed={chip.id === "focus" ? focusOn : undefined}
                  onClick={() => triggerAlert(chip.id)}
                >
                  {chip.icon}
                  {chip.label}
                </button>
              ))}
            </div>
          </div>
        </div>
        <p className="hint" aria-live="polite">
          {hint}
        </p>
        <p className="tip">
          <Glyph name="tray" size={15} />
          Shift-click or drag a box to pick several files, then drop them on the notch. Switch to
          WhatsApp in the {platform === "mac" ? "Dock" : "taskbar"} and pull the stack back down
          into the chat. ⌃⇧ over a file opens Orbit; your own files work too.
        </p>
      </div>
    </section>
  );
}

/* ---------- Design board ---------- */

const sample: Snapshot = {
  track: tracks[0],
  position: 84,
  playing: true,
  timerLeft: 18_000,
  timerPaused: false,
  callPhase: "live",
  callSeconds: 754,
  muted: false,
  provider: "facetime",
  camera: true,
  sharing: false,
  speaking: 1,
  focusOn: true,
  shelf: deskFiles,
  send: { via: "airdrop", files: [deskFiles[0]] },
  toolRun: { tool: tools.upscale, files: [deskFiles[1]] },
  liked: true,
  output: "AirPods Pro",
  video: { position: 512, playing: true },
  shareFiles: [deskFiles[0]],
  notes: [{ ...noteSamples.whatsapp, id: "n1" }],
  clips: [
    { id: "s1", kind: "image", value: WALL, pos: "64% 32%", source: "Screenshot", time: "now" },
    ...clipSeed,
  ],
  downloads: [
    {
      id: "d1",
      name: "Frieren S1E04.mkv",
      kind: "video",
      size: 1240,
      progress: 0.42,
      paused: false,
    },
    { id: "d2", name: "Lecture 07 Notes.pdf", kind: "pdf", size: 18, progress: 0.8, paused: false },
  ],
  replyTo: { app: "whatsapp", from: "Maya Chen" },
  copied: clipSeed[1],
  lastDownload: { name: "Lecture 07 Notes.pdf", kind: "pdf" },
  stack: { tab: "tasks", tasks: taskSeed, ideas: ideaSeed },
  session: { mode: "study", left: 1_734_000, length: 3_000_000, paused: false, held: 3 },
  hud: { kind: "volume", level: 0.56 },
  privacy: { app: "zoom", camera: true, mic: true },
  record: { seconds: 83, paused: false },
  toast: { glyph: "video", color: tint.red, text: "Recording saved", detail: "On Shelf" },
};
const withCall = (provider: ProviderId, extra: Partial<Snapshot> = {}): Snapshot => ({
  ...sample,
  provider,
  ...extra,
});
const sampleFiles: Record<ShelfFile["kind"], ShelfFile> = {
  image: deskFiles[1],
  pdf: deskFiles[0],
  zip: deskFiles[2],
  doc: { id: "notes", name: "Notes.docx", kind: "doc", x: 0, y: 0 },
  audio: { id: "memo", name: "Voice Memo.m4a", kind: "audio", x: 0, y: 0 },
  video: { id: "rec", name: "Screen Recording.mov", kind: "video", x: 0, y: 0 },
};
const orbitView = (
  kind: ShelfFile["kind"] | ShelfFile[],
  target: DropTarget,
  pull = 1,
  spin = 8,
): View => ({
  kind: "drop",
  files: Array.isArray(kind) ? kind : [sampleFiles[kind]],
  target,
  pull,
  spin,
  shift: 0,
});

const morePdfs: ShelfFile[] = [
  deskFiles[0],
  { id: "spec", name: "Spec v2.pdf", kind: "pdf", x: 0, y: 0 },
  { id: "brief", name: "Brief.pdf", kind: "pdf", x: 0, y: 0 },
];
const mixed = [deskFiles[1], deskFiles[0], deskFiles[2]];
const boardDesk: ShelfFile[] = [
  { ...deskFiles[1], x: 330, y: 112 },
  { ...deskFiles[0], x: 410, y: 112 },
  { ...deskFiles[2], x: 410, y: 200 },
];
const boardWin: Box = { x: 40, y: 46, w: 440, h: 232 };
const sentChat: ChatMessage[] = [
  chatSeed[0],
  { id: "sent", from: "me", files: [deskFiles[1], deskFiles[0]], time: "9:41" },
];
const withSend = (via: Send["via"], files: ShelfFile[]): Snapshot => ({
  ...sample,
  send: { via, files },
});
const withTool = (run: Tool, files: ShelfFile[]): Snapshot => ({
  ...sample,
  toolRun: { tool: run, files },
});

const liveCall = (layout: CallLayout): View => ({
  kind: "expanded",
  id: "call",
  variant: layout === "medium" ? undefined : layout,
});

type FrameSpec = {
  title: string;
  note?: string;
  view: View;
  snap?: Snapshot;
  height: number;
  offset?: { dx: number; dy: number };
  pinned?: { x: number; y: number };
  /** Desktop content around the island: files, app windows, a dragged stack. */
  scene?: (platform: Platform) => ReactNode;
  /** Freeze every animation halfway, to show an in-progress state. */
  mid?: boolean;
  /** Spans two columns, for cards wider than a normal artboard. */
  wide?: boolean;
};

/** One artboard: a slice of the desktop with the island in a fixed state, plus its measurements. */
function Frame({ frame, platform }: { frame: FrameSpec; platform: Platform }) {
  const anchor: Anchor = frame.pinned ? "float" : platform === "mac" ? "notch" : "float";
  const m = measure(frame.view, anchor);
  const shape =
    frame.view.kind === "drop"
      ? `${Math.round(m.w)} pt circle`
      : `${Math.round(m.w)} × ${Math.round(m.h)} · r${m.r}`;
  const where = m.y > 0 ? "detached" : anchor === "notch" ? "attached" : "floating";
  return (
    <figure className="frame" data-mid={frame.mid} data-wide={frame.wide}>
      <figcaption>
        <strong>{frame.title}</strong>
        <span className="frame-spec">
          {shape} · {frame.pinned ? "pinned" : where}
        </span>
        {frame.note && <span className="frame-note">{frame.note}</span>}
      </figcaption>
      <Stage width={frame.wide ? 1060 : 520} height={frame.height}>
        <div
          className="screen board-screen"
          data-platform={platform}
          style={{ width: frame.wide ? 1060 : 520, height: frame.height }}
        >
          <img className="wall" src={WALL} alt="" draggable={false} />
          {platform === "mac" && (
            <>
              <MenuBar full={false} />
              <span className="hw-notch" aria-hidden="true" />
            </>
          )}
          {frame.scene && (
            <div className="frame-scene" inert>
              {frame.scene(platform)}
            </div>
          )}
          {frame.pinned ? (
            <Island
              anchor="float"
              view={frame.view}
              snap={frame.snap ?? sample}
              interactive={false}
              top={frame.pinned.y}
              left={frame.pinned.x}
              pinned
            />
          ) : (
            <Island
              anchor={anchor}
              view={frame.view}
              snap={
                frame.mid ? { ...(frame.snap ?? sample), midway: true } : (frame.snap ?? sample)
              }
              interactive={false}
              top={14}
              offset={frame.offset}
            />
          )}
        </div>
      </Stage>
    </figure>
  );
}

const boardSections: { id: string; title: string; text: string; frames: FrameSpec[] }[] = [
  {
    id: "notch",
    title: "Notch states",
    text: "Compact lives in the menu bar, beside the camera. It only ever grows sideways.",
    frames: [
      { title: "Idle", view: { kind: "idle" }, height: 70 },
      { title: "Compact · Music", view: { kind: "compact", id: "music" }, height: 70 },
      { title: "Compact · Timer", view: { kind: "compact", id: "timer" }, height: 70 },
      {
        title: "Compact · Call",
        view: { kind: "compact", id: "call" },
        snap: withCall("meet"),
        height: 70,
      },
      { title: "Compact · Shelf", view: { kind: "compact", id: "shelf" }, height: 70 },
      {
        title: "Compact · Video",
        note: "Edge glow in the frame's colour while it plays.",
        view: { kind: "compact", id: "video" },
        height: 70,
      },
      {
        title: "Minimal · two activities",
        note: "Newest keeps the island, the other melts into a bubble.",
        view: { kind: "compact", id: "timer", bubble: "music" },
        height: 70,
      },
    ],
  },
  {
    id: "alerts",
    title: "Alerts",
    text: "Transient. They take over for 2.3–3.4 s, then morph back to whatever was there.",
    frames: [
      { title: "Charging", view: { kind: "alert", id: "charging" }, height: 70 },
      { title: "Focus", view: { kind: "alert", id: "focus" }, height: 70 },
      { title: "Timer done", view: { kind: "alert", id: "timerDone" }, height: 70 },
      { title: "AirPods connected", view: { kind: "alert", id: "airpods" }, height: 140 },
      { title: "AirDrop · one file", view: { kind: "alert", id: "airdrop" }, height: 140 },
      {
        title: "AirDrop · 3 items · sending",
        view: { kind: "alert", id: "airdrop" },
        snap: withSend("airdrop", mixed),
        mid: true,
        height: 140,
      },
      {
        title: "WhatsApp · sending",
        note: "The recipient rides on the file.",
        view: { kind: "alert", id: "airdrop" },
        snap: withSend("whatsapp", [deskFiles[1]]),
        mid: true,
        height: 140,
      },
      {
        title: "WhatsApp · delivered",
        view: { kind: "alert", id: "airdrop" },
        snap: withSend("whatsapp", [deskFiles[1]]),
        height: 140,
      },
      {
        title: "Upscale · working",
        note: "A scan line wipes the result over the original.",
        view: { kind: "alert", id: "tool" },
        mid: true,
        height: 140,
      },
      { title: "Upscale · done", view: { kind: "alert", id: "tool" }, height: 140 },
      {
        title: "Remove background · working",
        view: { kind: "alert", id: "tool" },
        snap: withTool(tools.removeBg, [deskFiles[1]]),
        mid: true,
        height: 140,
      },
      {
        title: "Merge PDFs · 3 files",
        view: { kind: "alert", id: "tool" },
        snap: withTool(tools.merge, morePdfs),
        mid: true,
        height: 140,
      },
    ],
  },
  {
    id: "expanded",
    title: "Expanded cards",
    text: "Anything taller than the menu bar detaches 10 pt below the notch with four round corners.",
    frames: [
      {
        title: "Music",
        note: "Artwork-tinted backdrop, draggable scrubber.",
        view: { kind: "expanded", id: "music" },
        height: 270,
      },
      { title: "Timer", view: { kind: "expanded", id: "timer" }, height: 140 },
      { title: "Shelf", view: { kind: "expanded", id: "shelf" }, height: 210 },
      {
        title: "Music · Seeking",
        note: "Hover shows where you'd land. Click to jump, drag to scrub.",
        view: { kind: "expanded", id: "music" },
        snap: { ...sample, seekPreview: 0.66 },
        height: 270,
      },
      {
        title: "Video",
        note: "Any player: YouTube, Netflix, local files.",
        view: { kind: "expanded", id: "video" },
        height: 400,
      },
      {
        title: "Video · Large",
        note: "Drag an edge or corner: 380 up to 60% of the screen. Settles on 440, 560 or 680 if close.",
        view: { kind: "expanded", id: "video", box: videoCard(680) },
        height: 500,
        wide: true,
      },
      {
        title: "Video · Seeking",
        note: "The bubble previews the frame at that point.",
        view: { kind: "expanded", id: "video" },
        snap: { ...sample, seekPreview: 0.72 },
        height: 400,
      },
    ],
  },
  {
    id: "tools",
    title: "Tool results",
    text: "Each Orbit tool has its own picture of the work, its own pattern and its own number. No checkmarks.",
    frames: (
      [
        ["compress", [sampleFiles.zip]],
        ["upscale", [sampleFiles.image]],
        ["removeBg", [sampleFiles.image]],
        ["wallpaper", [sampleFiles.image]],
        ["toPdf", [sampleFiles.image]],
        ["merge", morePdfs],
        ["split", [sampleFiles.pdf]],
        ["toImages", [sampleFiles.pdf]],
        ["sign", [sampleFiles.pdf]],
        ["extract", [sampleFiles.zip]],
        ["trim", [sampleFiles.audio]],
        ["transcribe", [sampleFiles.audio]],
        ["toGif", [sampleFiles.video]],
        ["archive", mixed],
        ["share", [sampleFiles.doc]],
      ] as [keyof typeof tools, ShelfFile[]][]
    ).flatMap(([id, files], index): FrameSpec[] => {
      const frame: FrameSpec = {
        title: tools[id].label,
        view: { kind: "alert", id: "tool" },
        snap: withTool(tools[id], files),
        height: 140,
      };
      // The first two also show the work in progress.
      return index < 2
        ? [{ ...frame, title: `${frame.title} · working`, mid: true }, frame]
        : [frame];
    }),
  },
  {
    id: "notify",
    title: "Notifications & share",
    text: "Messages, mail and coding agents land in the notch. Reply without leaving what you're doing.",
    frames: [
      ...(Object.keys(noteApps) as NoteApp[]).map((app): FrameSpec => ({
        title: noteApps[app].name,
        note:
          app === "claude" || app === "antigravity"
            ? "Agents get a plate in their colour instead of a face."
            : undefined,
        view: { kind: "notify" },
        snap: { ...sample, notes: [{ ...noteSamples[app], id: app }] },
        height: 160,
      })),
      {
        title: "Reply",
        note: "The card grows a field. Enter sends, Esc backs out.",
        view: { kind: "notify", replying: true },
        height: 230,
      },
      {
        title: "Reply · agent",
        note: "Agents offer their likely answers as one-tap replies.",
        view: { kind: "notify", replying: true },
        snap: { ...sample, notes: [{ ...noteSamples.claude, id: "c" }] },
        height: 230,
      },
      { title: "Replied", view: { kind: "alert", id: "replySent" }, height: 70 },
      {
        title: "Queue",
        note: "More waiting: a +N chip shows the next one.",
        view: { kind: "notify" },
        snap: {
          ...sample,
          notes: [
            { ...noteSamples.discord, id: "q1" },
            { ...noteSamples.mail, id: "q2" },
            { ...noteSamples.claude, id: "q3" },
          ],
        },
        height: 160,
      },
      {
        title: "Share sheet",
        note: "Orbit's Share opens this: pick where it goes.",
        view: { kind: "share" },
        height: 200,
      },
      {
        title: "Sent · Messages",
        view: { kind: "alert", id: "airdrop" },
        snap: withSend("messages", [deskFiles[1]]),
        height: 140,
      },
      {
        title: "Sent · Mail",
        view: { kind: "alert", id: "airdrop" },
        snap: withSend("mail", [deskFiles[0]]),
        height: 140,
      },
      {
        title: "Sent · Discord",
        view: { kind: "alert", id: "airdrop" },
        snap: withSend("discord", mixed),
        mid: true,
        height: 140,
      },
    ],
  },
  {
    id: "utility",
    title: "Clipboard & downloads",
    text: "Screenshots go to the clipboard, not the desktop. Downloads report in and land on the Shelf.",
    frames: [
      {
        title: "Clipboard",
        note: "Click a tile to copy it again. x forgets it; Clear forgets everything.",
        view: { kind: "clipboard" },
        height: 250,
      },
      {
        title: "Screenshot",
        note: "The shot flies into the clipboard instead of onto the desktop.",
        view: { kind: "alert", id: "screenshot" },
        height: 70,
      },
      { title: "Copied", view: { kind: "alert", id: "copied" }, height: 70 },
      {
        title: "Clipboard · empty",
        view: { kind: "clipboard" },
        snap: { ...sample, clips: [] },
        height: 250,
      },
      { title: "Compact · Downloads", view: { kind: "compact", id: "download" }, height: 70 },
      {
        title: "Downloads",
        note: "Size, speed, time left. Pause or cancel each one.",
        view: { kind: "expanded", id: "download" },
        height: 260,
      },
      {
        title: "Downloaded",
        note: "The file moves onto the Shelf, ready to drag anywhere.",
        view: { kind: "alert", id: "downloaded" },
        height: 70,
      },
    ],
  },
  {
    id: "mini",
    title: "Miniplayer",
    text: "Pop the video out of the notch. Drag it anywhere, resize from any corner, hide the controls.",
    frames: [
      {
        title: "Controls on hover",
        note: "Back to notch · enlarge · hide controls · close. Scrub with previews.",
        view: { kind: "compact", id: "music" },
        scene: () => (
          <MiniPlayer
            mini={{ x: 100, y: 70, w: 320, bare: false, held: false }}
            snap={sample}
            actions={staticActions}
            showUi
          />
        ),
        height: 280,
      },
      {
        title: "Clean",
        note: "Controls hidden: just the picture. Hover shows only the eye.",
        view: { kind: "compact", id: "music" },
        scene: () => (
          <MiniPlayer
            mini={{ x: 100, y: 70, w: 320, bare: true, held: false }}
            snap={sample}
            actions={staticActions}
            showUi
          />
        ),
        height: 280,
      },
      {
        title: "Resizing",
        note: "Any edge or corner, or pinch. 280 minimum, 70% of the screen maximum.",
        view: { kind: "compact", id: "music" },
        scene: () => (
          <MiniPlayer
            mini={{ x: 80, y: 60, w: 360, bare: false, held: true, sizing: true }}
            snap={sample}
            actions={staticActions}
          />
        ),
        height: 300,
      },
      {
        title: "Snapped to a corner",
        note: "Near an edge, it settles against it, clear of the menu bar and Dock.",
        view: { kind: "idle" },
        scene: (platform) => (
          <>
            <MiniPlayer
              mini={{ x: 260, y: 150, w: 248, bare: false, held: false }}
              snap={sample}
              actions={staticActions}
            />
            {platform === "mac" && <Dock front="finder" />}
          </>
        ),
        height: 360,
      },
      {
        title: "Enlarged",
        note: "Double-click to switch between 320 and 600 wide. Corners resize freely, 16:9 locked.",
        view: { kind: "idle" },
        scene: () => (
          <MiniPlayer
            mini={{ x: 380, y: 50, w: 600, bare: false, held: false }}
            snap={sample}
            actions={staticActions}
            showUi
          />
        ),
        height: 410,
        wide: true,
      },
    ],
  },
  {
    id: "system",
    title: "System",
    text: "The things you touch all day: levels, privacy, batteries, lyrics, a command bar, screen recording.",
    frames: [
      ...(Object.keys(huds) as HudKind[]).map((kind): FrameSpec => ({
        title: huds[kind].label,
        note:
          kind === "volume"
            ? "Replaces the big box mid-screen. Drag or scroll the bar to adjust."
            : undefined,
        view: { kind: "hud", hud: kind },
        snap: {
          ...sample,
          hud: { kind, level: kind === "volume" ? 0.56 : kind === "brightness" ? 0.8 : 0.3 },
        },
        height: 70,
      })),
      {
        title: "Volume · muted",
        view: { kind: "hud", hud: "volume" },
        snap: { ...sample, hud: { kind: "volume", level: 0 } },
        height: 70,
      },
      {
        title: "Camera in use",
        note: "Green for camera, orange for mic, beside the app's badge.",
        view: { kind: "compact", id: "privacy" },
        height: 70,
      },
      {
        title: "Camera in use · open",
        note: "Cut either off in one click.",
        view: { kind: "expanded", id: "privacy" },
        height: 150,
      },
      {
        title: "Batteries",
        note: "Hover the idle notch for half a second. Low levels turn red.",
        view: { kind: "batteries" },
        height: 180,
      },
      {
        title: "Lyrics",
        note: "One line at a time in the cover's colour, the next one waiting below.",
        view: { kind: "expanded", id: "music" },
        snap: { ...sample, lyrics: true },
        height: 270,
      },
      {
        title: "Command · maths",
        note: "⌘K. The answer is live as you type; Enter copies it.",
        view: { kind: "command" },
        snap: { ...sample, commandDraft: "(1200 - 340) * 18%" },
        height: 170,
      },
      {
        title: "Command · units",
        view: { kind: "command" },
        snap: { ...sample, commandDraft: "5 km in mi" },
        height: 170,
      },
      {
        title: "Command · timer",
        view: { kind: "command" },
        snap: { ...sample, commandDraft: "timer 25" },
        height: 170,
      },
      {
        title: "Command · task",
        view: { kind: "command" },
        snap: { ...sample, commandDraft: "task read chapter 5" },
        height: 170,
      },
      { title: "Recording", view: { kind: "compact", id: "record" }, height: 70 },
      {
        title: "Recording · open",
        view: { kind: "expanded", id: "record" },
        height: 140,
      },
      {
        title: "Recording saved",
        view: { kind: "alert", id: "toast" },
        height: 70,
      },
    ],
  },
  {
    id: "stack",
    title: "Stack",
    text: "Tasks, ideas and focus sessions, a hover away. Sessions hold notifications until the bell.",
    frames: [
      { title: "Tasks", view: { kind: "stack" }, height: 340 },
      {
        title: "Ideas",
        note: "Catch a thought without opening anything.",
        view: { kind: "stack" },
        snap: { ...sample, stack: { ...sample.stack, tab: "ideas" } },
        height: 340,
      },
      {
        title: "Focus",
        note: "Focus lets agents through. Study holds everything. Break holds nothing.",
        view: { kind: "stack" },
        snap: { ...sample, stack: { ...sample.stack, tab: "focus" } },
        height: 340,
      },
      { title: "Compact · Study", view: { kind: "compact", id: "session" }, height: 70 },
      {
        title: "Session",
        note: "A level drains with the time; held notifications are counted, not shown.",
        view: { kind: "expanded", id: "session" },
        height: 140,
      },
      {
        title: "Session · paused",
        view: { kind: "expanded", id: "session" },
        snap: { ...sample, session: { ...sample.session!, paused: true } },
        height: 140,
      },
    ],
  },
  {
    id: "ambient",
    title: "Ambient colour",
    text: "Cards borrow colour from what they show. Covers are sampled live; levels drain and fill. Compact pills stay black so they read as hardware.",
    frames: (tracks as readonly Track[])
      .map((item): FrameSpec => ({
        title: `Music · ${item.title}`,
        note: "Tint and waveform come from the cover, not a token.",
        view: { kind: "expanded", id: "music" } as View,
        snap: { ...sample, track: item },
        height: 270,
      }))
      .concat([
        {
          title: "Timer · 18 s left",
          note: "The orange level drains with the time.",
          view: { kind: "expanded", id: "timer" },
          snap: sample,
          height: 140,
        },
        {
          title: "Timer · 4 s left",
          view: { kind: "expanded", id: "timer" },
          snap: { ...sample, timerLeft: 4000 },
          height: 140,
        },
        {
          title: "Timer · Paused",
          note: "Paused levels lose their saturation.",
          view: { kind: "expanded", id: "timer" },
          snap: { ...sample, timerPaused: true },
          height: 140,
        },
        {
          title: "Shelf · mixed files",
          note: "Each file kind adds its own colour.",
          view: { kind: "expanded", id: "shelf" },
          snap: sample,
          height: 210,
        },
        {
          title: "Call · Live",
          note: "Provider colour meets the caller's.",
          view: { kind: "expanded", id: "call" },
          snap: withCall("whatsapp"),
          height: 260,
        },
        {
          title: "Charging · 82%",
          note: "The pill fills to the battery level.",
          view: { kind: "alert", id: "charging" },
          height: 70,
        },
      ]),
  },
  {
    id: "calls",
    title: "Calls",
    text: "One layout for every provider. Colour, glyph and capabilities change; structure doesn't.",
    frames: [
      ...providerIds.map((id) => ({
        title: `Incoming · ${providers[id].name}`,
        view: { kind: "expanded", id: "call", variant: "ringing" } as View,
        snap: withCall(id, { callPhase: "ringing" }),
        height: 150,
      })),
      ...callLayouts.map(({ id, name }): FrameSpec => {
        const [w, h] = callShape(id);
        const tall = h - 20;
        return {
          title: `${name} · ${w} × ${tall}`,
          note: {
            small: "A single row. Drag an edge or corner to snap to the next layout.",
            square: "Compact stage for a corner of the screen.",
            medium: "Default. Symmetric group, title, time capsule.",
            wide: "Everything on one line: faces, title, controls.",
            tall: "Portrait strip: tiles stacked, controls below.",
            large: "Video tiles, 2 × 2.",
            theater: "Up to six tiles, 3 × 2.",
          }[id],
          view: liveCall(id),
          snap: withCall(
            id === "tall" || id === "theater" ? "teams" : id === "wide" ? "slack" : "meet",
          ),
          height: tall + 60,
          wide: w > 520,
        };
      }),
      {
        title: "Stage · FaceTime audio",
        view: liveCall("medium"),
        snap: withCall("facetime"),
        height: 260,
      },
      {
        title: "Grid · 1:1",
        view: liveCall("large"),
        snap: withCall("whatsapp", { speaking: 0 }),
        height: 380,
      },
      {
        title: "Stage · muted, camera off",
        view: liveCall("medium"),
        snap: withCall("zoom", { muted: true, camera: false, sharing: true }),
        height: 260,
      },
      {
        title: "Call ended",
        note: "Badge and time fly from the card into the pill, like answering in reverse.",
        view: { kind: "alert", id: "callEnded" },
        snap: { ...sample, ended: { provider: "meet", seconds: 754, declined: false } },
        height: 70,
      },
      {
        title: "Declined",
        view: { kind: "alert", id: "callEnded" },
        snap: { ...sample, ended: { provider: "whatsapp", seconds: 0, declined: true } },
        height: 70,
      },
    ],
  },
  {
    id: "orbit",
    title: "Orbit",
    text: "Drop a file or press ⌃⇧ over one. Tools change with the file type; the centre keeps it on the Shelf.",
    frames: [
      {
        title: "Approaching",
        note: "Grows from 210 to 250 pt as the file nears.",
        view: orbitView("image", null, 0.3, 0),
        height: 330,
      },
      { title: "Image · Upscale", view: orbitView("image", "upscale"), height: 330 },
      { title: "PDF · Split pages", view: orbitView("pdf", "split", 1, 18), height: 330 },
      { title: "Archive · Extract", view: orbitView("zip", "extract", 1, -6), height: 330 },
      { title: "Audio · Transcribe", view: orbitView("audio", "transcribe", 1, 14), height: 330 },
      { title: "Video · Make GIF", view: orbitView("video", "toGif", 1, 12), height: 330 },
      { title: "Centre · Keep on Shelf", view: orbitView("pdf", "shelf", 1, 0), height: 330 },
      {
        title: "3 PDFs · Merge",
        note: "A selection travels as one stack with a count.",
        view: orbitView(morePdfs, "merge", 1, 10),
        height: 330,
      },
      {
        title: "Mixed selection · Make archive",
        note: "Mixed kinds get the tools that work for all of them.",
        view: orbitView(mixed, "archive", 1, -4),
        height: 330,
      },
      {
        title: "Image · WhatsApp",
        view: orbitView("image", "whatsapp", 1, 6),
        height: 330,
      },
    ],
  },
  {
    id: "tear",
    title: "Tear-off & pinning",
    text: "Pull a card away: a strand stretches, then snaps at 64 pt. Let go to pin it anywhere.",
    frames: [
      {
        title: "1 · Pulling",
        view: { kind: "expanded", id: "music" },
        offset: { dx: 10, dy: 22 },
        height: 300,
      },
      {
        title: "2 · Stretching",
        view: { kind: "expanded", id: "music" },
        offset: { dx: 24, dy: 52 },
        height: 330,
      },
      {
        title: "3 · Snapped free",
        view: { kind: "expanded", id: "music" },
        offset: { dx: 40, dy: 90 },
        height: 360,
      },
      {
        title: "4 · Pinned",
        note: "Grab handle, deeper shadow. Drop on the notch to dock.",
        view: { kind: "expanded", id: "call" },
        snap: withCall("discord"),
        pinned: { x: 290, y: 70 },
        height: 300,
      },
    ],
  },
  {
    id: "handoff",
    title: "Stash & hand off",
    text: "Pick several files, park them on the notch, switch apps, then pull the stack back down where it's needed.",
    frames: [
      {
        title: "1 · Select",
        note: "Shift-click or drag a box. Selected files get a tinted plate.",
        view: { kind: "idle" },
        scene: () => (
          <>
            <DesktopFiles
              files={boardDesk}
              selected={boardDesk.map((file) => file.id)}
              onGrab={noop}
              onHover={noop}
            />
            <span className="marquee" style={{ left: 284, top: 70, width: 176, height: 182 }} />
          </>
        ),
        height: 280,
      },
      {
        title: "2 · Carry",
        note: "The selection fans out; back cards trail the pointer on springs.",
        view: { kind: "idle" },
        scene: () => (
          <DragStack files={mixed} x={300} y={130} phase="drag" scale={1.05} spread={[-30, 24]} />
        ),
        height: 280,
      },
      {
        title: "3 · Stashed",
        note: "Files wait on the notch, whichever app is in front.",
        view: { kind: "compact", id: "shelf" },
        snap: { ...sample, shelf: mixed },
        scene: (platform) => platform === "mac" && <Dock front="finder" />,
        height: 280,
      },
      {
        title: "4 · Switch app",
        view: { kind: "compact", id: "shelf" },
        snap: { ...sample, shelf: mixed },
        scene: (platform) => (
          <>
            <ChatWindow box={boardWin} open messages={chatSeed} platform={platform} />
            {platform === "mac" && <Dock front="whatsapp" />}
          </>
        ),
        height: 330,
      },
      {
        title: "5 · Pull down",
        note: "Grab the pill and pull: the stack pours out. The chat lights up as a target.",
        view: { kind: "idle" },
        scene: (platform) => (
          <>
            <ChatWindow box={boardWin} open hot={3} messages={chatSeed} platform={platform} />
            {platform === "mac" && <Dock front="whatsapp" />}
            <DragStack files={mixed} x={380} y={130} phase="drag" scale={0.9} spread={[-14, -22]} />
          </>
        ),
        height: 330,
      },
      {
        title: "6 · Sent",
        note: "Photos group into one bubble, documents get their own rows.",
        view: { kind: "idle" },
        scene: (platform) => (
          <>
            <ChatWindow
              box={{ ...boardWin, h: 340 }}
              open
              messages={sentChat}
              platform={platform}
            />
            {platform === "mac" && <Dock front="whatsapp" />}
          </>
        ),
        height: 440,
      },
    ],
  },
];

const swatches: { group: string; items: [string, string][] }[] = [
  {
    group: "Island",
    items: [
      ["Surface", "#000000"],
      ["Text", "#FFFFFF"],
      ["Secondary", "rgba(235,235,245,0.6)"],
      ["Control", "rgba(118,118,128,0.34)"],
    ],
  },
  {
    group: "System tints",
    items: [
      ["Orange", tint.orange],
      ["Green", tint.green],
      ["Red", tint.red],
      ["Blue", "#0a84ff"],
      ["Indigo", tint.indigo],
      ["Pink", "#ff375f"],
    ],
  },
  {
    group: "Call providers",
    items: providerIds.map((id) => [providers[id].name, providers[id].color]),
  },
  {
    group: "Orbit tools",
    items: Object.values(tools).map((item) => [item.label, item.color] as [string, string]),
  },
];

function Foundations() {
  return (
    <section className="board-section" id="foundations">
      <header className="board-head">
        <h2>Foundations</h2>
        <p>Full values in design/01-foundations.md and design/tokens.json.</p>
      </header>
      <div className="swatch-groups">
        {swatches.map((group) => (
          <div className="swatch-group" key={group.group}>
            <h3>{group.group}</h3>
            <div className="swatches">
              {group.items.map(([name, value]) => (
                <div className="swatch" key={name + value}>
                  <span className="swatch-chip" style={{ background: value }} />
                  <span className="swatch-name">{name}</span>
                  <code>{value}</code>
                </div>
              ))}
            </div>
          </div>
        ))}
        <div className="swatch-group">
          <h3>Type</h3>
          <div className="type-ramp">
            <p style={{ fontSize: 36, fontWeight: 400 }}>
              0:29 <code>36 Regular · timer</code>
            </p>
            <p style={{ fontSize: 17, fontWeight: 600 }}>
              Design Review <code>17 Semibold · call title</code>
            </p>
            <p style={{ fontSize: 16, fontWeight: 600 }}>
              Low Tide <code>16 Semibold · card title</code>
            </p>
            <p style={{ fontSize: 13, fontWeight: 500, color: "rgba(235,235,245,.6)" }}>
              Lumen Coast <code>13 Medium · subtitle</code>
            </p>
            <p style={{ fontSize: 12.5, fontWeight: 600 }}>
              Charging <code>12.5 Semibold · compact</code>
            </p>
            <p style={{ fontSize: 11, fontWeight: 500, color: "rgba(235,235,245,.6)" }}>
              −2:43 <code>11 Medium · micro</code>
            </p>
          </div>
        </div>
      </div>
    </section>
  );
}

function Board({ platform }: { platform: Platform }) {
  return (
    <>
      <Foundations />
      {boardSections.map((section) => (
        <section className="board-section" id={section.id} key={section.id}>
          <header className="board-head">
            <h2>{section.title}</h2>
            <p>{section.text}</p>
          </header>
          <div className="frames">
            {section.frames.map((frame) => (
              <Frame key={frame.title} frame={frame} platform={platform} />
            ))}
          </div>
        </section>
      ))}
    </>
  );
}

export default function App() {
  const [platform, setPlatform] = useState<Platform>("mac");

  useEffect(() => {
    document.title = "Isle · Design board";
  }, []);

  const sections = [
    ["prototype", "Prototype"],
    ["foundations", "Foundations"],
    ["notch", "Notch"],
    ["alerts", "Alerts"],
    ["expanded", "Expanded"],
    ["tools", "Tools"],
    ["notify", "Notify"],
    ["utility", "Clipboard"],
    ["mini", "Miniplayer"],
    ["stack", "Stack"],
    ["system", "System"],
    ["ambient", "Ambient"],
    ["calls", "Calls"],
    ["orbit", "Orbit"],
    ["tear", "Tear-off"],
    ["handoff", "Hand off"],
  ];

  return (
    <>
      <svg width="0" height="0" style={{ position: "absolute" }} aria-hidden="true">
        <filter id="goo">
          <feGaussianBlur in="SourceGraphic" stdDeviation="5" />
          <feColorMatrix values="1 0 0 0 0  0 1 0 0 0  0 0 1 0 0  0 0 0 20 -9" />
        </filter>
      </svg>

      <nav className="board-bar" aria-label="Board">
        <span className="board-title">
          Isle <span>Design board</span>
        </span>
        <div className="board-links">
          {sections.map(([id, label]) => (
            <a key={id} href={`#${id}`}>
              {label}
            </a>
          ))}
        </div>
        <div className="segmented board-platform" role="group" aria-label="Frames platform">
          <button
            type="button"
            aria-pressed={platform === "mac"}
            onClick={() => setPlatform("mac")}
          >
            macOS
          </button>
          <button
            type="button"
            aria-pressed={platform === "windows"}
            onClick={() => setPlatform("windows")}
          >
            Windows
          </button>
        </div>
      </nav>

      <main className="board">
        <Hero platform={platform} setPlatform={setPlatform} />
        <Board platform={platform} />
        <p className="board-foot">
          Every frame is rendered by the same code as the prototype, so sizes and motion match the
          specs in the design folder. Music, calls and device data are simulated.
        </p>
      </main>
    </>
  );
}
