import type { Meta, StoryObj } from "@storybook/react";
import { SharedLiquiditySection } from "./SharedLiquiditySection";

const meta: Meta<typeof SharedLiquiditySection> = {
  title: "Landing/SharedLiquiditySection",
  component: SharedLiquiditySection,
  parameters: { layout: "fullscreen" },
};
export default meta;

type Story = StoryObj<typeof SharedLiquiditySection>;

export const Default: Story = {};
