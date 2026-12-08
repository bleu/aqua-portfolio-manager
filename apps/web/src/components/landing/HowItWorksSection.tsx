"use client";

import { useRef, useState, type KeyboardEvent, type ReactNode } from "react";
import { GUTTER } from "./LandingChrome";
import { HOW_IT_WORKS_ID } from "./HeroSection";
import { Reveal } from "./motion";
import { BasketsPreview, LimitsPreview, RebalancePreview, TargetsPreview } from "./StepPreviews";
import { cn } from "@/lib/cn";

type Step = { title: string; description: string; gradient: string; preview: ReactNode };

/** Copy and card colours from Figma frames "1" to "4" under the landing page (Hi-fi, User flows). */
const STEPS: Step[] = [
  {
    title: "Build your baskets",
    description: "Group supported tokens into baskets that reflect how you want to manage your exposure.",
    gradient: "from-[#f0f9fa] to-accent",
    preview: <BasketsPreview />,
  },
  {
    title: "Set your targets",
    description: "Decide how much exposure you want to maintain in each basket.",
    gradient: "from-[#f7f5f9] to-[#aa9eb7]",
    preview: <TargetsPreview />,
  },
  {
    title: "Configure your limits and fees",
    description: "Set your price tolerance and LP fee tier to define the conditions under which trades can execute.",
    gradient: "from-[#fcf3f0] to-[#d99d8e]",
    preview: <LimitsPreview />,
  },
  {
    title: "Let trades rebalance",
    description:
      "Keep your assets in your wallet and your capital available for other Aqua strategies. Trades routed through Aqua help move your allocations toward their targets.",
    gradient: "from-[#f0f9fa] to-[#d1bc94]",
    preview: <RebalancePreview />,
  },
];

const pad = (n: number) => String(n + 1).padStart(2, "0");

/** Figma's 818 x 443 card, scaled down below the widest breakpoint. The previews are examples, not live data.
 *  `previous` stays underneath while the new step fades in, so switching never flashes the page background. */
function PreviewCard({ step, previous }: { step: Step; previous?: Step }) {
  const layers = previous && previous !== step ? [previous, step] : [step];
  return (
    <Reveal className="relative mx-auto h-[186px] w-[343px] shrink-0 sm:h-[310px] sm:w-[573px] lg:mx-0 xl:h-[377px] xl:w-[695px] min-[1440px]:h-[443.41px] min-[1440px]:w-[818px]">
      {layers.map((layer) => (
        <div
          key={layer.title}
          aria-hidden="true"
          className={cn(
            "absolute left-0 top-0 h-[443.41px] w-[818px] origin-top-left scale-[0.42] overflow-clip rounded-[36px] bg-gradient-to-b sm:scale-[0.7] xl:scale-[0.85] min-[1440px]:scale-100",
            layer === step && "landing-fade z-10",
            layer.gradient,
          )}
        >
          {layer.preview}
        </div>
      ))}
    </Reveal>
  );
}

function StepText({ step, index, isActive }: { step: Step; index: number; isActive: boolean }) {
  return (
    <>
      <span className={cn("text-xs font-[510]", isActive ? "text-accent" : "text-accent-muted")}>
        {pad(index)} /{isActive && " HOW IT WORKS"}
      </span>
      <span className="flex items-center gap-2">
        {isActive && <img src="/landing/step-icon.svg" alt="" className="h-5 w-[27px] shrink-0" />}
        <span className={cn("text-[26px]", isActive ? "font-[510] text-ink-primary" : "text-ink-secondary")}>
          {step.title}
        </span>
      </span>
      {isActive && (
        <span className="landing-fade max-w-[380px] text-lg font-normal leading-normal text-ink-secondary">
          {step.description}
        </span>
      )}
    </>
  );
}

/** Small screens: the four steps as ordinary content, one after the other. */
function SequentialSteps() {
  return (
    <ol className="flex flex-col gap-16">
      {STEPS.map((step, i) => (
        <li key={step.title} className="flex flex-col items-start gap-6">
          <div className="flex flex-col items-start gap-3 leading-[1.4]">
            <StepText step={step} index={i} isActive />
          </div>
          <div className="w-full">
            <PreviewCard step={step} />
          </div>
        </li>
      ))}
    </ol>
  );
}

/** Desktop: the step list beside one illustration. The step changes only on click or keyboard. */
function TabbedSteps() {
  const [{ active, previous }, setSteps] = useState({ active: 0, previous: 0 });
  const tabs = useRef<(HTMLButtonElement | null)[]>([]);

  const select = (i: number) => setSteps((s) => (s.active === i ? s : { active: i, previous: s.active }));

  const onKeyDown = (e: KeyboardEvent) => {
    const delta = e.key === "ArrowDown" || e.key === "ArrowRight" ? 1 : e.key === "ArrowUp" || e.key === "ArrowLeft" ? -1 : 0;
    if (!delta) return;
    e.preventDefault();
    const next = (active + delta + STEPS.length) % STEPS.length;
    select(next);
    tabs.current[next]?.focus();
  };

  return (
    // The minimum height keeps the sections below still when a longer description opens.
    <div className="flex min-h-[460px] items-start justify-between gap-10">
      <div role="tablist" aria-orientation="vertical" aria-label="How it works" className="flex w-full max-w-[410px] flex-col gap-6">
        {STEPS.map((step, i) => (
          <button
            key={step.title}
            ref={(el) => {
              tabs.current[i] = el;
            }}
            id={`how-tab-${i}`}
            role="tab"
            type="button"
            aria-selected={i === active}
            aria-controls="how-panel"
            tabIndex={i === active ? 0 : -1}
            onClick={() => select(i)}
            onKeyDown={onKeyDown}
            className={cn(
              "flex w-full flex-col items-start gap-2 text-left leading-[1.4] transition-opacity duration-300 focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-accent",
              i !== active && "font-[510] opacity-50 hover:opacity-80",
            )}
          >
            <StepText step={step} index={i} isActive={i === active} />
          </button>
        ))}
      </div>
      <div id="how-panel" role="tabpanel" aria-labelledby={`how-tab-${active}`}>
        <PreviewCard step={STEPS[active]} previous={STEPS[previous]} />
      </div>
    </div>
  );
}

export function HowItWorksSection() {
  return (
    <section id={HOW_IT_WORKS_ID} className={`scroll-mt-10 ${GUTTER}`}>
      {/* Both layouts render on every load and only one is ever visible, so there's no
       *  first-paint/hydration mismatch waiting on a JS media-query read (unlike a `matches`
       *  state that defaults false until mount). */}
      <div className="lg:hidden">
        <SequentialSteps />
      </div>
      <div className="hidden lg:block">
        <TabbedSteps />
      </div>
    </section>
  );
}
