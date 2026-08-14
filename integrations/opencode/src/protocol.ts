export interface MessageEnvelope<T = Record<string, unknown>> {
  version: 1;
  id: string;
  type: string;
  timestamp: string;
  agent: string;
  sessionId?: string;
  payload: T;
}

export interface HelloPayload {
  clientId: string;
  pid: number;
  agentVersion: string;
}

export interface HelloAckPayload {
  serverVersion: string;
}

export interface AckPayload {
  messageId: string;
  success: boolean;
  error?: string;
}

export type TerminalTarget =
  | {
      kind: 'herdr';
      paneId: string;
      tabId?: string;
      workspaceId?: string;
      socketPath?: string;
      tty?: string;
      processPid?: number;
    }
  | {
      kind: 'tmux';
      paneId: string;
      socketPath?: string;
      tty?: string;
      processPid?: number;
    }
  | {
      kind: 'ghostty';
      tty?: string;
      processPid?: number;
    }
  | {
      kind: 'iterm2';
      sessionGuid?: string;
      tty?: string;
      processPid?: number;
    };

export interface SessionActivationContext {
  application?: string;
  pid?: number;
  terminalTarget?: TerminalTarget;
}

export interface SessionStartedPayload {
  projectPath: string;
  displayName: string;
  branch?: string;
  activationContext?: SessionActivationContext;
}

export interface SessionUpdatedPayload {
  status: 'idle' | 'working';
  currentTool?: string;
}

export interface QuestionOptionPayload {
  label: string;
  description?: string;
}

export interface QuestionItemPayload {
  question: string;
  header: string;
  options?: QuestionOptionPayload[];
  multiple?: boolean;
  custom?: boolean;
}

export interface QuestionRequestedPayload {
  questionId: string;
  tool?: string;
  questions: QuestionItemPayload[];
}

export interface QuestionResolvePayload {
  questionId: string;
  decision: 'answer' | 'reject';
  answers: string[][];
}

export interface PermissionRequestedPayload {
  permissionId: string;
  tool: string;
  description?: string;
  command?: string;
  workingDirectory?: string;
}

export interface PermissionResolvePayload {
  permissionId: string;
  decision: 'approve' | 'deny';
}

export function encodeMessage(msg: MessageEnvelope): string {
  return JSON.stringify(msg) + '\n';
}

export function parseMessage(line: string): MessageEnvelope | null {
  try {
    const parsed = JSON.parse(line);
    if (parsed && typeof parsed === 'object' && parsed.version === 1 && typeof parsed.type === 'string') {
      return parsed as MessageEnvelope;
    }
    return null;
  } catch {
    return null;
  }
}
