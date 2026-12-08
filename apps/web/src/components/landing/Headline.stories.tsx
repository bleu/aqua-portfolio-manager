import type { Meta, StoryObj } from "@storybook/react";
import { Word, words } from "./Headline";

const meta: Meta<typeof Word> = {
  title: "Landing/Headline",
  component: Word,
  decorators: [
    (Story) => (
      <div style={{ background: "#0b0d12", padding: 24, color: "#f3f4f6", fontSize: 32 }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

type Story = StoryObj<typeof Word>;

export const SingleWord: Story = {
  args: { line: 0, children: "extra hands" },
};

/** `words()` splits a full line into per-word reveal units, as used by HeroSection's headline. */
export const SplitLine: Story = {
  render: () => <h1>{words("Give your DeFi portfolio", 0)}</h1>,
};
