import type { Meta, StoryObj } from "@storybook/react";
import { HeadingSparkles } from "./HeadingSparkles";

const meta: Meta<typeof HeadingSparkles> = {
  title: "Landing/HeadingSparkles",
  component: HeadingSparkles,
  decorators: [
    (Story) => (
      <div style={{ background: "#0b0d12", padding: 24 }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

type Story = StoryObj<typeof HeadingSparkles>;

export const Default: Story = {};
