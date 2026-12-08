import type { CSSProperties, ReactNode } from "react";
import { cn } from "@/lib/cn";

type Box = { left?: number; right?: number; top: number; width: number; height: number };

type FrameProps = {
  wrapper: Box;
  size: { width: number; height?: number };
  transform?: CSSProperties["transform"];
  outerClassName?: string;
  innerClassName?: string;
  style?: CSSProperties;
  decorative?: boolean;
  children: ReactNode;
};

/** Shared placement box for `Decor`/`Tilted`: a centred outer box matching Figma's own bounding
 *  box for the rotated/tilted layer, with the unrotated content transformed inside it. */
function Frame({ wrapper, size, transform, outerClassName, innerClassName, style, decorative, children }: FrameProps) {
  return (
    <div
      aria-hidden={decorative ? "true" : undefined}
      className={cn("absolute flex items-center justify-center", decorative && "pointer-events-none", outerClassName)}
      style={{ left: wrapper.left, right: wrapper.right, top: wrapper.top, width: wrapper.width, height: wrapper.height }}
    >
      <div className={cn("flex-none", innerClassName)} style={{ width: size.width, height: size.height, transform, ...style }}>
        {children}
      </div>
    </div>
  );
}

export type DecorProps = {
  src: string;
  /** The box Figma reports for the rotated layer (its bounding box), in px inside the parent.
   *  Use `right` instead of `left` to keep the layer attached to the parent's right edge. */
  wrapper: Box;
  /** The layer's own, unrotated size in px. */
  size: { width: number; height: number };
  /** CSS transform of the layer. Order matters: CSS applies the rightmost function first, so
   *  every call site's `scaleY(-1) rotate(Xdeg)` rotates the layer, then flips it vertically. */
  transform?: CSSProperties["transform"];
  className?: string;
  /** Loads eagerly instead of lazily -- for layers visible without scrolling (the hero octopuses). */
  eager?: boolean;
};

/** A decorative, rotated brand illustration placed exactly as in Figma: a centred box for the
 *  rotated bounding box, with the unrotated layer transformed inside it. */
export function Decor({ src, wrapper, size, transform, className, eager }: DecorProps) {
  return (
    <Frame wrapper={wrapper} size={size} transform={transform} outerClassName={className} decorative>
      <img src={src} alt="" className="block size-full max-w-none" loading={eager ? "eager" : "lazy"} decoding="async" />
    </Frame>
  );
}

export type TiltedProps = {
  wrapper: Box;
  size: { width: number; height?: number };
  transform?: CSSProperties["transform"];
  className?: string;
  style?: CSSProperties;
  children: ReactNode;
};

/** Same placement as `Decor`, for live content (cards) instead of an image. */
export function Tilted({ wrapper, size, transform, className, style, children }: TiltedProps) {
  return (
    <Frame wrapper={wrapper} size={size} transform={transform} innerClassName={className} style={style}>
      {children}
    </Frame>
  );
}
