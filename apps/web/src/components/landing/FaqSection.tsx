"use client";

import { useId, useState } from "react";
import { GUTTER } from "./LandingChrome";
import { FAQ } from "./faq";
import { Reveal } from "./motion";
import { cn } from "@/lib/cn";

export function FaqSection() {
  const [open, setOpen] = useState<number | null>(0);
  const baseId = useId();

  return (
    <section className={`flex flex-col items-start justify-between gap-10 lg:flex-row lg:items-start ${GUTTER}`}>
      <Reveal className="flex flex-col gap-6 lg:motion-safe:sticky lg:top-12">
        <img src="/landing/faq-bubble.svg" alt="" className="landing-draw h-[69px] w-24" />
        <h2 className="font-display text-[clamp(36px,2vw+20px,52px)] font-normal leading-[1.24] text-ink-primary">
          Fair
          <br />
          questions.
        </h2>
      </Reveal>

      <div className="w-full border-t border-[#292c30] lg:w-[662px]">
        {FAQ.map((item, i) => {
          const isOpen = open === i;
          const buttonId = `${baseId}-q${i}`;
          const panelId = `${baseId}-a${i}`;
          return (
            <div key={item.question} className="border-b border-[#292c30] py-8">
              <h3>
                <button
                  id={buttonId}
                  type="button"
                  aria-expanded={isOpen}
                  aria-controls={panelId}
                  onClick={() => setOpen(isOpen ? null : i)}
                  className="flex w-full items-start justify-between gap-4 text-left focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-accent"
                >
                  <span className="flex items-start gap-4 leading-[1.4] sm:gap-[42px]">
                    <span
                      className={cn(
                        "font-geist-mono w-[25px] shrink-0 text-lg font-medium",
                        isOpen ? "text-accent" : "text-accent-muted",
                      )}
                    >
                      {String(i + 1).padStart(2, "0")}
                    </span>
                    <span
                      className={cn(
                        "max-w-[520px] text-xl font-[510] sm:text-[26px]",
                        isOpen ? "text-ink-primary" : "text-ink-secondary",
                      )}
                    >
                      {item.question}
                    </span>
                  </span>
                  <span className="relative size-8 shrink-0">
                    {(["chevron", "close"] as const).map((icon) => (
                      <img
                        key={icon}
                        src={`/landing/faq-${icon}.svg`}
                        alt=""
                        className={cn(
                          "absolute inset-0 size-8 motion-safe:transition-[opacity,rotate] motion-safe:duration-300",
                          (icon === "close") === isOpen ? "rotate-0 opacity-100" : "opacity-0",
                          icon === "close" && !isOpen && "-rotate-90",
                          icon === "chevron" && isOpen && "rotate-90",
                        )}
                      />
                    ))}
                  </span>
                </button>
              </h3>
              {/* Always rendered so the height can animate; `inert` keeps closed answers out of reach. */}
              <div
                id={panelId}
                role="region"
                aria-labelledby={buttonId}
                inert={!isOpen}
                className={cn(
                  "grid motion-safe:transition-[grid-template-rows,opacity,visibility] motion-safe:[transition-duration:320ms,180ms,320ms]",
                  isOpen ? "visible grid-rows-[1fr] opacity-100" : "invisible grid-rows-[0fr] opacity-0",
                )}
              >
                <div className="overflow-hidden">
                  <div className="flex flex-col gap-4 pl-10 pt-6 text-base leading-normal text-ink-secondary sm:pl-[67px] sm:text-lg">
                    {item.answer.map((paragraph) => (
                      <p key={paragraph}>{paragraph}</p>
                    ))}
                  </div>
                </div>
              </div>
            </div>
          );
        })}
      </div>
    </section>
  );
}
