import { type DeepsecPlugin, defineConfig } from "deepsec/config";
import { swiftSensitiveSurface } from "./matchers/swift-sensitive-surface.js";
import { swiftUrlPathControls } from "./matchers/swift-url-path-controls.js";

const collabuteMobilePlugin: DeepsecPlugin = {
  name: "collabute-mobile-swift",
  matchers: [swiftSensitiveSurface, swiftUrlPathControls],
};

export default defineConfig({
  projects: [
    {
      id: "collabute-mobile",
      root: "..",
      priorityPaths: [
        "App/",
        "Packages/Auth/",
        "Packages/Networking/",
        "Packages/Realtime/",
        "Packages/Audio/",
        "Packages/Chat/",
        "Packages/Meetings/",
        "Packages/Obvee/",
        "Packages/Flow/",
        "Packages/Routines/",
        "Packages/Profile/",
        "Config/",
      ],
    },
    // <deepsec:projects-insert-above>
  ],
  plugins: [collabuteMobilePlugin],
});
