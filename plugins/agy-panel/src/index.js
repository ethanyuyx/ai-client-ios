import { readFileSync } from "node:fs";
import {
  createAgySideChat,
  getAgyOverview,
  readAgyArtifact,
  readAgyTranscript,
  readSessionFile,
  resolveAgyProfileDir,
  sendAgySideQuestionMessage,
} from "./store.js";

const manifest = JSON.parse(readFileSync(new URL("../package.json", import.meta.url), "utf8"));
const AGY_AGENTS = new Set(["agy-app", "agy"]);

function setSecurityHeaders(reply) {
  reply.header("Cache-Control", "no-store");
  reply.header("X-Content-Type-Options", "nosniff");
}

const PIER_ERROR_SYMBOL = Symbol.for("ai-pier.error.v1");

function httpError(code, message, status = 400) {
  const err = new Error(message);
  err[PIER_ERROR_SYMBOL] = true;
  err.code = code;
  err.status = status;
  err.statusCode = status;
  return err;
}

function hasPluginOnDevice(device) {
  if (device.local) return true;
  return Array.isArray(device.plugins) && device.plugins.some((p) => p.id === "agy-panel");
}

function registerNode(host, options = {}) {
  const profileDir = resolveAgyProfileDir(options.profileDir ?? host.config?.profileDir);

  host.registerMethod("overview", async (params) => {
    return getAgyOverview(profileDir, params?.nativeId);
  });

  host.registerMethod("transcript", async (params) => {
    return readAgyTranscript(profileDir, params?.nativeId, params?.targetId, params?.targetKind, {
      limit: params?.limit,
    });
  });

  host.registerMethod("artifact", async (params) => {
    return readAgyArtifact(profileDir, params?.nativeId, params?.relPath);
  });

  host.registerMethod("readFile", async (params) => {
    return readSessionFile(profileDir, {
      nativeId: params?.nativeId,
      cwd: params?.cwd,
      path: params?.path,
      baseDir: params?.baseDir,
    });
  });

  host.registerMethod("sendSideQuestion", async (params) => {
    return sendAgySideQuestionMessage(
      profileDir,
      params?.nativeId,
      params?.targetId,
      params?.text,
      params?.model
    );
  });

  host.registerMethod("createSideChat", async (params) => {
    return createAgySideChat(profileDir, params?.nativeId, {
      title: params?.title,
      quotedText: params?.quotedText,
      text: params?.text,
      model: params?.model,
    });
  });
}

function registerServer(host, options = {}) {
  const rpcTimeoutMs = 30_000;

  async function findSession(sessionId) {
    const catalog = await host.listSessions();
    const found = catalog.sessions.find((item) => item.id === sessionId);
    if (found) return found;
    try {
      const cfg = await host.readSessionConfiguration(sessionId);
      return cfg.session;
    } catch {
      return undefined;
    }
  }

  async function resolveSessionTarget(req, sessionIdRaw, mode = "read") {
    const principal = host.getRequestPrincipal(req);
    if (!principal) {
      throw httpError("access_denied", "仅限已认证用户访问 Agy Panel。", 403);
    }
    const sessionId = typeof sessionIdRaw === "string" ? sessionIdRaw.trim() : "";
    if (!sessionId) {
      throw httpError("invalid_request", "缺少 sessionId 参数。", 400);
    }
    const action = mode === "write" ? "reply" : "read";
    const allowed = await host.authorizeSession(req, action, sessionId);
    if (!allowed) {
      throw httpError(
        "access_denied",
        mode === "write" ? "无权向该会话的 Side Chat 发送消息。" : "无权读取该会话的 Agy Panel 数据。",
        403
      );
    }
    const session = await findSession(sessionId);
    if (!session) {
      throw httpError("session_not_found", `未找到目标会话：${sessionId}`, 404);
    }

    const devices = await host.listDevices();
    const targetDeviceId = session.device?.id;
    const device = targetDeviceId
      ? devices.find((d) => d.id === targetDeviceId)
      : devices.find((d) => d.local);

    if (!device) {
      throw httpError("device_not_found", "会话所属设备不存在。", 404);
    }
    if (!device.online) {
      throw httpError("device_offline", `目标设备离线：${device.name}`, 503);
    }

    const agent = String(session.agent || "");
    const nativeId = String(session.nativeId || "").trim();
    const cwd = typeof session.cwd === "string" ? session.cwd.trim() : "";

    return {
      sessionId,
      agent,
      nativeId,
      cwd,
      supported: AGY_AGENTS.has(agent) && Boolean(nativeId),
      deviceId: device.id,
      deviceName: device.name,
      local: Boolean(device.local),
      pluginAvailable: hasPluginOnDevice(device),
    };
  }

  async function invokeNode(target, method, params) {
    if (!target.pluginAvailable) {
      throw httpError(
        "plugin_unavailable_on_device",
        `目标设备（${target.deviceName}）未启用 agy-panel 插件。`,
        501
      );
    }
    return host.callDevicePlugin(target.deviceId, "agy-panel", method, params, {
      timeoutMs: rpcTimeoutMs,
    });
  }

  host.registerRoutes((api) => {
    api.get(
      "/plugins/agy-panel/overview",
      {
        schema: {
          querystring: {
            type: "object",
            additionalProperties: false,
            required: ["sessionId"],
            properties: {
              sessionId: { type: "string", minLength: 1, maxLength: 256 },
            },
          },
        },
      },
      async (req, reply) => {
        setSecurityHeaders(reply);
        const target = await resolveSessionTarget(req, req.query.sessionId);
        if (!target.supported) {
          return {
            sessionId: target.sessionId,
            nativeId: target.nativeId || null,
            agent: target.agent,
            supported: false,
            deviceId: target.deviceId,
            deviceName: target.deviceName,
            sideQuestions: [],
            subagents: [],
            artifacts: [],
            counts: { sideQuestions: 0, subagents: 0, artifacts: 0 },
          };
        }
        const data = await invokeNode(target, "overview", { nativeId: target.nativeId });
        return {
          sessionId: target.sessionId,
          nativeId: target.nativeId,
          agent: target.agent,
          supported: true,
          deviceId: target.deviceId,
          deviceName: target.deviceName,
          ...data,
        };
      }
    );

    api.get(
      "/plugins/agy-panel/transcript",
      {
        schema: {
          querystring: {
            type: "object",
            additionalProperties: false,
            required: ["sessionId", "targetId"],
            properties: {
              sessionId: { type: "string", minLength: 1, maxLength: 256 },
              targetId: { type: "string", minLength: 1, maxLength: 128 },
              targetKind: { type: "string", enum: ["side_question", "subagent"] },
              limit: { type: ["integer", "string"] },
            },
          },
        },
      },
      async (req, reply) => {
        setSecurityHeaders(reply);
        const target = await resolveSessionTarget(req, req.query.sessionId);
        if (!target.supported) {
          throw httpError("unsupported_agent", "仅 Antigravity 会话支持读取 Side Question 与 Sub-agent 对话。", 400);
        }
        let limit;
        if (req.query.limit !== undefined && req.query.limit !== null && req.query.limit !== "") {
          const parsed = Number.parseInt(String(req.query.limit), 10);
          if (!Number.isFinite(parsed) || parsed < 1 || parsed > 500) {
            throw httpError("invalid_request", "limit 必须在 1 到 500 之间。", 400);
          }
          limit = parsed;
        }
        const data = await invokeNode(target, "transcript", {
          nativeId: target.nativeId,
          targetId: req.query.targetId,
          targetKind: req.query.targetKind,
          limit,
        });
        return {
          sessionId: target.sessionId,
          ...data,
        };
      }
    );

    api.get(
      "/plugins/agy-panel/artifact",
      {
        schema: {
          querystring: {
            type: "object",
            additionalProperties: false,
            required: ["sessionId", "relPath"],
            properties: {
              sessionId: { type: "string", minLength: 1, maxLength: 256 },
              relPath: { type: "string", minLength: 1, maxLength: 1024 },
            },
          },
        },
      },
      async (req, reply) => {
        setSecurityHeaders(reply);
        const target = await resolveSessionTarget(req, req.query.sessionId);
        if (!target.supported) {
          throw httpError("unsupported_agent", "仅 Antigravity 会话支持读取 Brain Artifacts。", 400);
        }
        const data = await invokeNode(target, "artifact", {
          nativeId: target.nativeId,
          relPath: req.query.relPath,
        });
        return {
          sessionId: target.sessionId,
          ...data,
        };
      }
    );

    api.get(
      "/plugins/agy-panel/file",
      {
        schema: {
          querystring: {
            type: "object",
            additionalProperties: false,
            required: ["sessionId", "path"],
            properties: {
              sessionId: { type: "string", minLength: 1, maxLength: 256 },
              path: { type: "string", minLength: 1, maxLength: 2048 },
              baseDir: { type: "string", minLength: 1, maxLength: 2048 },
            },
          },
        },
      },
      async (req, reply) => {
        setSecurityHeaders(reply);
        const target = await resolveSessionTarget(req, req.query.sessionId);
        const data = await invokeNode(target, "readFile", {
          nativeId: target.nativeId,
          cwd: target.cwd,
          path: req.query.path,
          baseDir: req.query.baseDir,
        });
        return {
          sessionId: target.sessionId,
          ...data,
        };
      }
    );

    api.post(
      "/plugins/agy-panel/side-question/send",
      {
        schema: {
          body: {
            type: "object",
            additionalProperties: false,
            required: ["sessionId", "targetId", "text"],
            properties: {
              sessionId: { type: "string", minLength: 1, maxLength: 256 },
              targetId: { type: "string", minLength: 1, maxLength: 128 },
              text: { type: "string", minLength: 1, maxLength: 65536 },
              model: { type: "string", minLength: 1, maxLength: 128 },
            },
          },
        },
      },
      async (req, reply) => {
        setSecurityHeaders(reply);
        const target = await resolveSessionTarget(req, req.body.sessionId, "write");
        if (!target.supported) {
          throw httpError("unsupported_agent", "仅 Antigravity 会话支持向 Side Chat 发送消息。", 400);
        }
        const data = await invokeNode(target, "sendSideQuestion", {
          nativeId: target.nativeId,
          targetId: req.body.targetId,
          text: req.body.text,
          model: req.body.model,
        });
        if (data && data.ok === false) {
          throw httpError(
            data.code || "side_question_send_failed",
            data.message || "向 Side Chat 发送消息失败。",
            Number(data.status) || 400
          );
        }
        return {
          sessionId: target.sessionId,
          ...data,
        };
      }
    );

    api.post(
      "/plugins/agy-panel/side-question/create",
      {
        schema: {
          body: {
            type: "object",
            additionalProperties: false,
            required: ["sessionId", "text"],
            properties: {
              sessionId: { type: "string", minLength: 1, maxLength: 256 },
              title: { type: "string", minLength: 1, maxLength: 160 },
              quotedText: { type: "string", minLength: 1, maxLength: 65536 },
              text: { type: "string", minLength: 1, maxLength: 65536 },
              model: { type: "string", minLength: 1, maxLength: 128 },
            },
          },
        },
      },
      async (req, reply) => {
        setSecurityHeaders(reply);
        const target = await resolveSessionTarget(req, req.body.sessionId, "write");
        if (!target.supported) {
          throw httpError("unsupported_agent", "仅 Antigravity 会话支持开启 Side Chat。", 400);
        }
        const data = await invokeNode(target, "createSideChat", {
          nativeId: target.nativeId,
          title: req.body.title,
          quotedText: req.body.quotedText,
          text: req.body.text,
          model: req.body.model,
        });
        if (data && data.ok === false) {
          throw httpError(
            data.code || "side_chat_create_failed",
            data.message || "创建 Side Chat 失败。",
            Number(data.status) || 400
          );
        }
        return {
          sessionId: target.sessionId,
          ...data,
        };
      }
    );
  });

  host.registerAgentTool({
    name: "agy_panel_overview",
    title: "Agy Panel Overview",
    description: "List Side Questions (side chat), Sub-agents (child agents), and Brain Artifacts for an Antigravity session.",
    access: "read",
    annotations: { readOnlyHint: true },
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["sessionId"],
      properties: {
        sessionId: { type: "string", minLength: 1, maxLength: 256 },
      },
    },
    handler(args, ctx) {
      return ctx.request({
        method: "GET",
        url: `/api/plugins/agy-panel/overview?sessionId=${encodeURIComponent(String(args.sessionId))}`,
      });
    },
  });

  host.registerAgentTool({
    name: "agy_panel_transcript",
    title: "Agy Panel Transcript",
    description: "Read transcript entries of a Side Question or Sub-agent belonging to an Antigravity session.",
    access: "read",
    annotations: { readOnlyHint: true },
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["sessionId", "targetId"],
      properties: {
        sessionId: { type: "string", minLength: 1, maxLength: 256 },
        targetId: { type: "string", minLength: 1, maxLength: 128 },
        targetKind: { type: "string", enum: ["side_question", "subagent"] },
        limit: { type: "integer", minimum: 1, maximum: 500 },
      },
    },
    handler(args, ctx) {
      const q = new URLSearchParams({
        sessionId: String(args.sessionId),
        targetId: String(args.targetId),
      });
      if (args.targetKind) q.set("targetKind", String(args.targetKind));
      if (args.limit) q.set("limit", String(args.limit));
      return ctx.request({
        method: "GET",
        url: `/api/plugins/agy-panel/transcript?${q.toString()}`,
      });
    },
  });

  host.registerAgentTool({
    name: "agy_panel_artifact",
    title: "Agy Panel Artifact",
    description: "Read a Markdown, text, code, or image artifact from an Antigravity session brain directory.",
    access: "read",
    annotations: { readOnlyHint: true },
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["sessionId", "relPath"],
      properties: {
        sessionId: { type: "string", minLength: 1, maxLength: 256 },
        relPath: { type: "string", minLength: 1, maxLength: 1024 },
      },
    },
    handler(args, ctx) {
      const q = new URLSearchParams({
        sessionId: String(args.sessionId),
        relPath: String(args.relPath),
      });
      return ctx.request({
        method: "GET",
        url: `/api/plugins/agy-panel/artifact?${q.toString()}`,
      });
    },
  });
}

export function createAgyPanelPlugin(options = {}) {
  return {
    protocolVersion: 1,
    id: "agy-panel",
    name: "Antigravity Side Chat, Sub-agents & Artifacts",
    description: manifest.description,
    version: manifest.version,
    node(host) {
      registerNode(host, options);
    },
    server(host) {
      registerServer(host, options);
    },
  };
}

const agyPanelPlugin = createAgyPanelPlugin();
export default agyPanelPlugin;
