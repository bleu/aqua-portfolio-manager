import type { Meta, StoryObj } from "@storybook/react";
import { Decor, Tilted } from "./Decor";

const meta: Meta<typeof Decor> = {
  title: "Landing/Decor",
  component: Decor,
  decorators: [
    (Story) => (
      <div style={{ position: "relative", width: 400, height: 400, overflow: "hidden", background: "#f0f9fa" }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

type Story = StoryObj<typeof Decor>;

/** One of the hero section's two rotated octopus illustrations. */
export const HeroOctopus: Story = {
  args: {
    src: "/landing/hero-octopus-a.svg",
    wrapper: { left: 0, top: -120, width: 400, height: 400 },
    size: { width: 320, height: 330 },
    transform: "scaleY(-1) rotate(74.65deg)",
  },
};

export const Eager: Story = {
  args: { ...HeroOctopus.args, eager: true },
};

export const TiltedCard: StoryObj<typeof Tilted> = {
  render: (args) => <Tilted {...args} />,
  args: {
    wrapper: { left: 20, top: 20, width: 300, height: 200 },
    size: { width: 260, height: 160 },
    transform: "rotate(-6deg)",
    className: "rounded-[20px] bg-[#17181b] shadow-[4px_0px_10px_2px_rgba(0,0,0,0.25)]",
    children: <div className="flex size-full items-center justify-center text-sm text-white">Tilted content</div>,
  },
};
