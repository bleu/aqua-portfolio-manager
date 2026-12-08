import type { Meta, StoryObj } from "@storybook/react";
import { LinkButton } from "./LinkButton";

const meta: Meta<typeof LinkButton> = {
  title: "Landing/LinkButton",
  component: LinkButton,
  decorators: [
    (Story) => (
      <div style={{ background: "#f0f9fa", padding: 24 }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

type Story = StoryObj<typeof LinkButton>;

export const Ghost: Story = {
  args: { variant: "ghost", href: "#how-it-works", icon: "arrow-down", children: "How it works" },
};

export const Outline: Story = {
  args: { variant: "outline", href: "#how-it-works", icon: "arrow-down", children: "How it works" },
};

export const External: Story = {
  args: { variant: "ghost", external: true, href: "https://1inch.com/aqua/learn", children: "Learn about Aqua" },
};
