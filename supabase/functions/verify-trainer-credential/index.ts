import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "@supabase/supabase-js";
import { lookupCredential, validateInput } from "./kspo.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      ...cors,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
  });

function serviceKey(): string | undefined {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  return (raw ? JSON.parse(raw).default : undefined) ||
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: cors });
  }
  if (request.method !== "POST") {
    return reply(405, { message: "POST 요청만 지원해요." });
  }
  try {
    const authorization = request.headers.get("Authorization") ?? "";
    if (!/^Bearer\s+\S+$/i.test(authorization)) {
      return reply(401, { message: "로그인이 필요해요." });
    }
    const url = Deno.env.get("SUPABASE_URL");
    const key = serviceKey();
    if (!url || !key) {
      return reply(503, {
        message:
          "공단 조회 서버를 준비 중이에요. 서류 심사로 제출할 수 있어요.",
      });
    }
    const database = createClient(url, key, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: {
        fetch: (url, options) =>
          fetch(url, { ...options, signal: AbortSignal.timeout(8000) }),
      },
    });
    // Never trust an unverified JWT's subject, including when gateway JWT
    // verification is disabled for new Supabase signing keys.
    const { data: auth, error: authError } = await database.auth.getUser(
      authorization.replace(/^Bearer\s+/i, ""),
    );
    if (authError || !auth.user || auth.user.is_anonymous) {
      return reply(401, { message: "로그인이 필요해요." });
    }
    const account = createClient(url, key, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: {
        headers: { Authorization: authorization },
        fetch: (url, options) =>
          fetch(url, { ...options, signal: AbortSignal.timeout(8000) }),
      },
    });
    const { data: access, error: accessError } = await account.rpc(
      "get_my_business_access",
    );
    if (
      accessError || access?.user?.id !== auth.user.id ||
      !access?.available_roles?.includes("member")
    ) {
      return reply(403, {
        message: "계정 상태를 확인한 뒤 다시 로그인해주세요.",
      });
    }
    const reader = request.body?.getReader();
    if (!reader) return reply(400, { message: "자격증 정보를 확인해주세요." });
    const chunks: Uint8Array[] = [];
    let size = 0;
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > 2048) {
        await reader.cancel();
        return reply(413, { message: "요청이 너무 커요." });
      }
      chunks.push(value);
    }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.length;
    }
    let raw: unknown;
    try {
      raw = JSON.parse(new TextDecoder().decode(bytes));
    } catch {
      return reply(400, { message: "자격증 정보를 확인해주세요." });
    }
    const input = validateInput(raw);
    if (!input) {
      return reply(400, {
        message: "이름, 숫자 8자리 이내 발급번호와 자격증 구분을 확인해주세요.",
      });
    }
    // This service-only RPC reserves an attempt under a per-account database
    // lock before any external request, making limits survive edge restarts.
    const { data: id, error: reserveError } = await database.rpc(
      "reserve_trainer_credential_verification",
      {
        owner_id: auth.user.id,
        holder_name: input.holderName,
        credential_number: input.credentialNumber,
        qualification_code: input.qualificationCode,
      },
    );
    if (reserveError) {
      return reply(reserveError.code === "P0001" ? 429 : 503, {
        message: reserveError.code === "P0001"
          ? "조회가 잦아요. 잠시 후 다시 확인해주세요."
          : "조회 결과를 저장하지 못했어요. 서류 심사로 제출할 수 있어요.",
      });
    }
    const result = await lookupCredential(input);
    const checkedAt = new Date().toISOString();
    const { error: saveError } = await database.from(
      "trainer_credential_verifications",
    ).update({
      ...result,
      checked_at: checkedAt,
    }).eq("id", id).eq("user_id", auth.user.id);
    if (saveError) {
      return reply(503, {
        message: "조회 결과를 저장하지 못했어요. 서류 심사로 제출할 수 있어요.",
      });
    }
    return reply(200, { id, ...result, checked_at: checkedAt });
  } catch {
    // Do not log certificate numbers, names, tokens or upstream response bodies.
    return reply(503, {
      message: "공단 조회를 완료하지 못했어요. 서류 심사로 제출할 수 있어요.",
    });
  }
});
