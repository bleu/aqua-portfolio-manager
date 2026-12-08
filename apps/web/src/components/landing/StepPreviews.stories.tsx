import type { Meta, StoryObj } from "@storybook/react";
import { BasketsPreview, TargetsPreview, LimitsPreview, RebalancePreview } from "./StepPreviews";

/* Each preview is laid out on Figma's 818 x 443 "How it works" card -- see the previews' own
 * file-level comment -- so every story renders inside that same box. */

const meta: Meta = {
  title: "Landing/StepPreviews",
  decorators: [
    (Story) => (
      <div style={{ position: "relative", width: 818, height: 443.41, overflow: "clip", borderRadius: 36, background: "#f0f9fa" }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

export const Baskets: StoryObj<typeof BasketsPreview> = {
  render: () => <BasketsPreview />,
};

export const Targets: StoryObj<typeof TargetsPreview> = {
  render: () => <TargetsPreview />,
};

export const Limits: StoryObj<typeof LimitsPreview> = {
  render: () => <LimitsPreview />,
};

export const Rebalance: StoryObj<typeof RebalancePreview> = {
  render: () => <RebalancePreview />,
};
