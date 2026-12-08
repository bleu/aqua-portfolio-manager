import type { Meta, StoryObj } from "@storybook/react";
import { FooterCopyright, FooterNav } from "./FooterBrand";

const meta: Meta = {
  title: "Composed/FooterBrand",
  decorators: [
    (Story) => (
      <div style={{ display: "flex", gap: 24, alignItems: "center", padding: 24 }}>
        <Story />
      </div>
    ),
  ],
};
export default meta;

export const Copyright: StoryObj<typeof FooterCopyright> = {
  render: () => <FooterCopyright />,
};

export const Nav: StoryObj<typeof FooterNav> = {
  render: (args) => <FooterNav {...args} />,
};
