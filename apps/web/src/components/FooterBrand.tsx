import { AQUA_URL, BLEU_URL, DOCS_URL } from "@/lib/links";

/** The "© 2026 Built by [BLEU logo]" line, shared by every footer variant so the two can't drift
 *  (e.g. the logo's own height) the way they previously did. */
export function FooterCopyright() {
  return (
    <span className="flex items-center gap-1">
      © 2026 Built by
      <img src="/bleu-logo.svg" alt="BLEU" className="h-[11.164px]" />
    </span>
  );
}

/** The Documentation / About Bleu / About Aqua link row, shared by every footer variant so the
 *  destinations have one source of truth instead of drifting independently (one footer previously
 *  kept placeholder `href="#"`s after the other was wired to real URLs). */
export function FooterNav({ linkClassName }: { linkClassName?: string }) {
  const className = linkClassName ?? "hover:text-accent";
  return (
    <nav aria-label="Footer" className="flex items-center gap-10">
      <a href={DOCS_URL} target="_blank" rel="noopener noreferrer" className={className}>
        Documentation
      </a>
      <a href={BLEU_URL} target="_blank" rel="noopener noreferrer" className={className}>
        About Bleu
      </a>
      <a href={AQUA_URL} target="_blank" rel="noopener noreferrer" className={className}>
        About Aqua
      </a>
    </nav>
  );
}
