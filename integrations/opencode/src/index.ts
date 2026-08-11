import { createAgentHUDAdapter, type OpenCodePluginInput } from './adapter.js';

export default function AgentHUDPlugin(input: OpenCodePluginInput) {
  const adapter = createAgentHUDAdapter(input);
  return adapter.hooks;
}
