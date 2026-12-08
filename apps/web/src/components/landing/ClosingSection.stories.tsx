import type { Meta, StoryObj } from "@storybook/react";
import { ClosingSection } from "./ClosingSection";

const meta: Meta<typeof ClosingSection> = {
  title: "Landing/ClosingSection",
  component: ClosingSection,
  parameters: { layout: "fullscreen" },
};
export default meta;

type Story = StoryObj<typeof ClosingSection>;

export const Default: Story = {
  args: { onLaunch: () => {} },
};

export const Connecting: Story = {
  args: { onLaunch: () => {}, isConnecting: true },
};
