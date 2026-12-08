import type { Meta, StoryObj } from "@storybook/react";
import { ValueSection } from "./ValueSection";

const meta: Meta<typeof ValueSection> = {
  title: "Landing/ValueSection",
  component: ValueSection,
  parameters: { layout: "fullscreen" },
};
export default meta;

type Story = StoryObj<typeof ValueSection>;

export const Default: Story = {};
