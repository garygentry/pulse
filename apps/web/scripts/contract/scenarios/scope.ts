// The default-silence-scope parity fixture group. The cases arrive with the parity fixture; until then the group
// holds no fixture.

import type { ScenarioModule } from "./index.js";

export const scopeScenarios: ScenarioModule = {
  group: "scope",
  operation: "default-silence-scope",
  async build() {
    return [];
  },
};
