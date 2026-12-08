import type { Meta, StoryObj } from "@storybook/react";
import { ChartLayers } from "./ChartLayers";

const meta: Meta<typeof ChartLayers> = {
  title: "Landing/ChartLayers",
  component: ChartLayers,
  decorators: [
    (Story) => (
      <div style={{ width: 400, background: "#17181b", padding: 16 }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

type Story = StoryObj<typeof ChartLayers>;

export const HeroCard: Story = {
  args: { set: 1, height: 137.392 },
};

export const HowItWorksCard: Story = {
  args: { set: 2, height: 190 },
};
