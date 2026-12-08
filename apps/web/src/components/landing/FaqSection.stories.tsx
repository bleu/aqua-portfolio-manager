import type { Meta, StoryObj } from "@storybook/react";
import { FaqSection } from "./FaqSection";

const meta: Meta<typeof FaqSection> = {
  title: "Landing/FaqSection",
  component: FaqSection,
  parameters: { layout: "fullscreen" },
};
export default meta;

type Story = StoryObj<typeof FaqSection>;

export const Default: Story = {};
