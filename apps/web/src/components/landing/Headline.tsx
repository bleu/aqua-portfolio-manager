import type { ReactNode } from "react";
import { timing } from "./motion";

const LINE_STAGGER = 120;

/** One unit of the headline that can't break across lines, revealed with the rest of its line.
 *  Pure CSS, so the text never waits for JavaScript to appear. `line` follows the desktop layout;
 *  narrower screens wrap further but keep the same order. */
export function Word({ line, className = "", children }: { line: number; className?: string; children: ReactNode }) {
  return (
    <span className={`landing-headline relative inline-block ${className}`} style={timing(line * LINE_STAGGER)}>
      {children}
    </span>
  );
}

export function words(text: string, line: number) {
  return text.split(" ").map((word, i) => (
    <span key={`${word}-${i}`}>
      <Word line={line}>{word}</Word>{" "}
    </span>
  ));
}
