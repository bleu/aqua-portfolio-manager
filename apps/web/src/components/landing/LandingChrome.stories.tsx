import type { Meta, StoryObj } from "@storybook/react";
import { LandingHeader, LandingFooter, LaunchButton } from "./LandingChrome";

const meta: Meta<typeof LandingHeader> = {
  title: "Landing/LandingChrome",
  parameters: { layout: "fullscreen" },
};
export default meta;

export const Header: StoryObj<typeof LandingHeader> = {
  render: (args) => <LandingHeader {...args} />,
  args: { onLaunch: () => {} },
};

export const HeaderConnecting: StoryObj<typeof LandingHeader> = {
  render: (args) => <LandingHeader {...args} />,
  args: { onLaunch: () => {}, isConnecting: true },
};

export const Footer: StoryObj<typeof LandingFooter> = {
  render: () => <LandingFooter />,
};

export const LaunchButtonDefault: StoryObj<typeof LaunchButton> = {
  render: (args) => <LaunchButton {...args} />,
  args: { onLaunch: () => {} },
};
