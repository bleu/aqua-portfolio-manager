import type { Meta, StoryObj } from "@storybook/react";
import { HowItWorksSection } from "./HowItWorksSection";

const meta: Meta<typeof HowItWorksSection> = {
  title: "Landing/HowItWorksSection",
  component: HowItWorksSection,
  parameters: { layout: "fullscreen" },
};
export default meta;

type Story = StoryObj<typeof HowItWorksSection>;

/** Renders both the mobile (stacked) and desktop (tabbed) layouts -- only one is visible at a
 *  given viewport width, via `lg:` breakpoint classes. Resize the Storybook viewport to compare. */
export const Default: Story = {};
