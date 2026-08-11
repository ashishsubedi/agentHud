import { createAgentHUDAdapter } from './adapter.js';
export default function AgentHUDPlugin(input) {
    const adapter = createAgentHUDAdapter(input);
    return adapter.hooks;
}
