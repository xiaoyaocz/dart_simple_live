#!/usr/bin/env node
/**
 * 自动关闭指定用户（默认 m26nop）开启的 GitHub Discussions。
 *
 * 两种模式：
 * - cloud（GitHub Actions）：每个讨论按其 node ID 做确定性哈希，映射到 6~8 小时之间
 *   的固定延迟，到点关闭。无状态、可重复，同一讨论每次运行得到相同阈值，不会随机漂移。
 * - local（本地 .bat）：讨论开启满 6 小时即关闭（抓到就关）。
 *
 * 环境变量：
 * - GITHUB_TOKEN      具备 discussions 写权限的 token（必填）
 * - GITHUB_REPOSITORY owner/name（默认 June6699/dart_simple_live）
 * - TARGET_LOGIN      目标作者登录名（默认 m26nop）
 * - MODE              cloud | local（默认 cloud）
 * - MIN_HOURS         最小延迟小时（默认 6）
 * - MAX_HOURS         最大延迟小时（默认 8，仅 cloud 生效）
 * - CLOSE_REASON      RESOLVED | OUTDATED | DUPLICATE（默认 OUTDATED）
 * - DRY_RUN           true 时只报告不真正关闭（默认 false）
 */

const TOKEN = process.env.GITHUB_TOKEN;
const [OWNER, NAME] = (process.env.GITHUB_REPOSITORY || "June6699/dart_simple_live").split("/");
const TARGET = process.env.TARGET_LOGIN || "m26nop";
const MODE = (process.env.MODE || "cloud").toLowerCase();
const MIN_HOURS = Number(process.env.MIN_HOURS ?? 6);
const MAX_HOURS = Number(process.env.MAX_HOURS ?? 8);
const CLOSE_REASON = process.env.CLOSE_REASON || "OUTDATED";
const DRY_RUN = (process.env.DRY_RUN || "false").toLowerCase() === "true";

if (!TOKEN) {
  console.error("缺少 GITHUB_TOKEN");
  process.exit(1);
}

const HOUR = 3600 * 1000;

// FNV-1a 32 位哈希，归一化到 [0,1)
function hashUnit(str) {
  let h = 0x811c9dc5;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return (h >>> 0) / 4294967296;
}

async function graphql(query, variables = {}) {
  const res = await fetch("https://api.github.com/graphql", {
    method: "POST",
    headers: {
      Authorization: `bearer ${TOKEN}`,
      "Content-Type": "application/json",
      Accept: "application/vnd.github+json",
    },
    body: JSON.stringify({ query, variables }),
  });
  const body = await res.json();
  if (body.errors) {
    throw new Error(body.errors.map((e) => e.message).join("; "));
  }
  return body.data;
}

// 分页拉取目标用户所有 open 讨论
async function fetchOpenDiscussions() {
  const query = `
    query($owner:String!, $name:String!, $cursor:String){
      repository(owner:$owner, name:$name){
        discussions(first:100, after:$cursor, states:[OPEN],
                    orderBy:{field:CREATED_AT, direction:DESC}){
          pageInfo{ hasNextPage endCursor }
          nodes{ id number createdAt author{ login } }
        }
      }
    }`;
  const out = [];
  let cursor = null;
  do {
    const data = await graphql(query, { owner: OWNER, name: NAME, cursor });
    const d = data.repository.discussions;
    for (const node of d.nodes) {
      if (node.author && node.author.login === TARGET) out.push(node);
    }
    cursor = d.pageInfo.hasNextPage ? d.pageInfo.endCursor : null;
  } while (cursor);
  return out;
}

async function closeDiscussion(id) {
  const mutation = `
    mutation($id:ID!, $reason:DiscussionCloseReason){
      closeDiscussion(input:{discussionId:$id, reason:$reason}){
        discussion{ number url }
      }
    }`;
  const data = await graphql(mutation, { id, reason: CLOSE_REASON });
  return data.closeDiscussion.discussion;
}

function thresholdMs(node) {
  if (MODE === "local") return MIN_HOURS * HOUR;
  const span = Math.max(0, MAX_HOURS - MIN_HOURS) * HOUR;
  return MIN_HOURS * HOUR + hashUnit(node.id) * span;
}

(async () => {
  console.log(`模式=${MODE} 目标用户=${TARGET} 仓库=${OWNER}/${NAME} DRY_RUN=${DRY_RUN}`);
  const nodes = await fetchOpenDiscussions();
  console.log(`目标用户当前 open 讨论数=${nodes.length}`);
  const now = Date.now();
  let closed = 0;
  for (const node of nodes) {
    const age = now - new Date(node.createdAt).getTime();
    const threshold = thresholdMs(node);
    const delayHours = threshold / HOUR;
    if (age >= threshold) {
      if (DRY_RUN) {
        console.log(`[DRY] #${node.number} age=${(age / HOUR).toFixed(2)}h ≥ 阈值=${delayHours.toFixed(2)}h，将关闭`);
      } else {
        const d = await closeDiscussion(node.id);
        console.log(`已关闭 #${node.number}（age=${(age / HOUR).toFixed(2)}h, 阈值=${delayHours.toFixed(2)}h）→ ${d.url}`);
      }
      closed++;
    } else {
      console.log(`跳过 #${node.number} age=${(age / HOUR).toFixed(2)}h 阈值=${delayHours.toFixed(2)}h，剩余 ${((threshold - age) / HOUR).toFixed(2)}h`);
    }
  }
  console.log(`完成，本次${DRY_RUN ? "应关闭" : "关闭"} ${closed} 个讨论`);
})().catch((e) => {
  console.error("执行失败:", e.message);
  process.exit(1);
});
