import { Button } from "@/components/Button";
import { AQUA_URL, BLEU_URL, DOCS_URL } from "./links";

/** Horizontal page gutter shared by every landing section (Figma: 80px at the 1636px frame). */
export const GUTTER = "px-[clamp(24px,4.9vw,120px)]";

export type LaunchProps = { onLaunch?: () => void; isConnecting?: boolean };

/** Shared hover, press and keyboard focus treatment for every "Launch app" button. */
export const CTA_MOTION =
  "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent motion-safe:transition-[transform,background-color,filter] motion-safe:duration-200 motion-safe:enabled:hover:scale-[1.03] motion-safe:enabled:active:scale-[0.97] enabled:hover:brightness-110";

const FOOTER_LINK =
  "bg-gradient-to-r from-current to-current bg-[length:0%_1px] bg-left-bottom bg-no-repeat hover:bg-[length:100%_1px] hover:text-accent focus-visible:bg-[length:100%_1px] focus-visible:text-accent motion-safe:transition-[background-size,color] motion-safe:duration-200";

export function LaunchButton({ onLaunch, isConnecting, className }: LaunchProps & { className?: string }) {
  return (
    <Button variant="accent" className={`${CTA_MOTION} ${className ?? ""}`} disabled={isConnecting} onClick={onLaunch}>
      {isConnecting ? "Connecting…" : "Launch app"}
    </Button>
  );
}

export function LandingHeader({ onLaunch, isConnecting }: LaunchProps) {
  return (
    <header className={`flex items-center justify-between pt-10 ${GUTTER}`}>
      <div className="flex items-center gap-1">
        <img src="/landing/header-octopus.svg" alt="" className="size-9 -scale-x-100" />
        <span className="font-display text-[32px] font-normal text-accent">Trim</span>
      </div>
      <LaunchButton onLaunch={onLaunch} isConnecting={isConnecting} />
    </header>
  );
}

export function LandingFooter() {
  return (
    <footer
      className={`flex flex-col items-center justify-between gap-4 pb-[62px] pt-8 text-sm leading-5 tracking-[0.25px] text-ink-primary sm:flex-row ${GUTTER}`}
    >
      <span className="flex items-center gap-1">
        © 2026 Built by
        <img src="/bleu-logo.svg" alt="BLEU" className="h-[11.164px]" />
      </span>
      <nav aria-label="Footer" className="flex items-center gap-10">
        <a href={DOCS_URL} target="_blank" rel="noopener noreferrer" className={FOOTER_LINK}>
          Documentation
        </a>
        <a href={BLEU_URL} target="_blank" rel="noopener noreferrer" className={FOOTER_LINK}>
          About Bleu
        </a>
        <a href={AQUA_URL} target="_blank" rel="noopener noreferrer" className={FOOTER_LINK}>
          About Aqua
        </a>
      </nav>
    </footer>
  );
}
