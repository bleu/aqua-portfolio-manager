"use client";

import { useEffect, useRef, useState, type HTMLAttributes } from "react";

/** True while the media query matches. False during server rendering. */
export function useMediaQuery(query: string) {
  const [matches, setMatches] = useState(false);
  useEffect(() => {
    const list = window.matchMedia(query);
    const update = () => setMatches(list.matches);
    update();
    list.addEventListener("change", update);
    return () => list.removeEventListener("change", update);
  }, [query]);
  return matches;
}

/** Marks its subtree for the CSS in globals.css: `data-inview` flips to true once, the first time
 *  the block is seen (entrance reveals); `data-visible` follows the viewport (ambient loops). */
export function Reveal({
  children,
  immediate = false,
  ...rest
}: HTMLAttributes<HTMLDivElement> & { /** Above the fold: play on load, without waiting for JavaScript. */ immediate?: boolean }) {
  const ref = useRef<HTMLDivElement>(null);
  const [seen, setSeen] = useState(immediate);
  const [visible, setVisible] = useState(true);

  useEffect(() => {
    const node = ref.current;
    if (!node) return;
    const observer = new IntersectionObserver(
      ([entry]) => {
        setVisible(entry.isIntersecting);
        if (entry.intersectionRatio >= 0.15) setSeen(true);
      },
      { threshold: [0, 0.15] },
    );
    observer.observe(node);
    return () => observer.disconnect();
  }, []);

  return (
    <div ref={ref} data-inview={seen} data-visible={visible} {...rest}>
      {children}
    </div>
  );
}

/** Sets the animation delay (and cycle, for loops) read by the landing animation classes. */
export function timing(delay: number, cycle?: number) {
  return { "--delay": `${delay}ms`, ...(cycle ? { "--cycle": `${cycle}ms` } : {}) } as React.CSSProperties;
}
