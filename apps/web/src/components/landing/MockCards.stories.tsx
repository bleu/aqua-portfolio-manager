import type { Meta, StoryObj } from "@storybook/react";
import { HeroPortfolioCard, HeroTargetCard, StatsCard, AllocationChartCard } from "./MockCards";

/* Every figure on these cards is example data, not live or historical performance -- see the
 * cards' own file-level comment. */

const meta: Meta = {
  title: "Landing/MockCards",
  decorators: [
    (Story) => (
      <div style={{ background: "#0b0d12", padding: 24 }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

export const HeroPortfolio: StoryObj<typeof HeroPortfolioCard> = {
  render: (args) => <HeroPortfolioCard {...args} />,
};

export const HeroTarget: StoryObj<typeof HeroTargetCard> = {
  render: (args) => <HeroTargetCard {...args} />,
};

export const Stats: StoryObj<typeof StatsCard> = {
  render: (args) => <StatsCard {...args} />,
};

export const AllocationChart: StoryObj<typeof AllocationChartCard> = {
  render: (args) => <AllocationChartCard {...args} />,
};
