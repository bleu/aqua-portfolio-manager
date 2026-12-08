import type { Meta, StoryObj } from "@storybook/react";
import { Reveal } from "./motion";

const meta: Meta<typeof Reveal> = {
  title: "Landing/Reveal",
  component: Reveal,
  decorators: [
    (Story) => (
      <div style={{ background: "#0b0d12", padding: 24, color: "#f3f4f6" }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

type Story = StoryObj<typeof Reveal>;

/** `immediate`: plays on load without waiting for an IntersectionObserver entry -- for
 *  above-the-fold content like the hero. */
export const Immediate: Story = {
  args: { immediate: true, children: "Revealed immediately" },
};

/** Default: waits for the block to scroll into view before marking `data-inview`. */
export const OnScroll: Story = {
  args: { children: "Revealed once scrolled into view" },
};
