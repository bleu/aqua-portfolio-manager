import type { AnchorHTMLAttributes } from "react";
import { cn } from "@/lib/cn";

export type LinkButtonProps = AnchorHTMLAttributes<HTMLAnchorElement> & {
  /** "ghost" is bold text only (links on mint cards); "outline" adds Figma's subtle border. */
  variant?: "ghost" | "outline";
  /** Opens in a new tab and adds the arrow icon. */
  external?: boolean;
  icon?: "arrow-up-right" | "arrow-down";
};

/** Figma's "Actions/Button/Primary" used as a text link on a light surface. */
export function LinkButton({ variant = "ghost", external, icon, className, children, ...rest }: LinkButtonProps) {
  const iconName = icon ?? (external ? "arrow-up-right" : undefined);
  return (
    <a
      className={cn(
        "group/link inline-flex h-12 items-center justify-center gap-2 rounded-full px-[18px] text-[15px] text-[#0a0c16] transition-opacity hover:opacity-80 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-surface-card",
        variant === "ghost" && "font-bold",
        variant === "outline" && "border border-[#292c30] font-[590]",
        className,
      )}
      {...(external ? { target: "_blank", rel: "noopener noreferrer" } : {})}
      {...rest}
    >
      <span
        className={cn(
          iconName === "arrow-up-right" &&
            "bg-gradient-to-r from-current to-current bg-[length:0%_1px] bg-left-bottom bg-no-repeat motion-safe:transition-[background-size] motion-safe:duration-200 group-hover/link:bg-[length:100%_1px] group-focus-visible/link:bg-[length:100%_1px]",
        )}
      >
        {children}
      </span>
      {iconName && (
        <img
          src={`/landing/${iconName}.svg`}
          alt=""
          className={cn(
            "size-6 motion-safe:transition-transform motion-safe:duration-200",
            iconName === "arrow-down"
              ? "motion-safe:group-hover/link:translate-y-[3px]"
              : "motion-safe:group-hover/link:-translate-y-[3px] motion-safe:group-hover/link:translate-x-[3px] motion-safe:group-focus-visible/link:-translate-y-[3px] motion-safe:group-focus-visible/link:translate-x-[3px]",
          )}
        />
      )}
    </a>
  );
}
