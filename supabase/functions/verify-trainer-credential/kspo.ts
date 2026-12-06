// This is the site's browser endpoint, not a versioned public API. Keep all
// transport and response assumptions here; failures fall back to manual review.
export const qualifications: Record<string, string> = {
  PSC1: "1급 전문스포츠지도사",
  PSC2: "2급 전문스포츠지도사",
  LSC1: "1급 생활스포츠지도사",
  LSC2: "2급 생활스포츠지도사",
  HEXM: "건강운동관리사",
  DSC1: "1급 장애인스포츠지도사",
  DSC2: "2급 장애인스포츠지도사",
  YUSC: "유소년스포츠지도사",
  OLSC: "노인스포츠지도사",
};

export interface CredentialInput {
  holderName: string;
  credentialNumber: string;
  qualificationCode: string;
}

export interface CredentialResult {
  status: "matched" | "not_found" | "administrative_action" | "unavailable";
  message: string;
  details: string[];
}

export const unavailable = (): CredentialResult => ({
  status: "unavailable",
  message: "공단 조회를 완료하지 못했어요. 서류 심사로 제출할 수 있어요.",
  details: [],
});

export function validateInput(raw: unknown): CredentialInput | null {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
  const data = raw as Record<string, unknown>;
  if (
    typeof data.holderName !== "string" ||
    typeof data.credentialNumber !== "string" ||
    typeof data.qualificationCode !== "string"
  ) return null;
  const holderName = data.holderName.trim();
  const credentialNumber = data.credentialNumber.trim();
  if (
    !holderName || new TextEncoder().encode(holderName).length > 60 ||
    /[\u0000-\u001f\u007f]/.test(holderName) ||
    !/^[0-9]{1,8}$/.test(credentialNumber) ||
    !Object.hasOwn(qualifications, data.qualificationCode)
  ) return null;
  return {
    holderName,
    credentialNumber,
    qualificationCode: data.qualificationCode,
  };
}

function record(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

const compact = (value: unknown) =>
  typeof value === "string" ? value.replace(/\s/g, "") : "";
const safeText = (value: unknown) =>
  typeof value === "string"
    ? value.replace(/[\u0000-\u001f\u007f]/g, " ").slice(0, 200)
    : "";

export function parseKspoResponse(
  raw: unknown,
  input: CredentialInput,
): CredentialResult {
  const data = record(raw);
  if (!data) return unavailable();
  // The live site uses HTTP 200 even for lookup errors. Only this exact
  // known no-data response is a negative match; all other errors are unknown.
  if (data.msgCd === "ERR_COMM_201") {
    return data.msgTxt === "해당 데이터가 없습니다."
      ? {
        status: "not_found",
        message: "입력한 정보와 일치하는 자격증을 찾지 못했어요.",
        details: [],
      }
      : unavailable();
  }
  if (typeof data.msgCd === "string" && data.msgCd.startsWith("ERR")) {
    return unavailable();
  }
  if (data.biList != null && !Array.isArray(data.biList)) return unavailable();
  if (Array.isArray(data.biList) && data.biList.length > 0) {
    const rows = data.biList.map(record);
    if (
      rows.some((row) =>
        !row || compact(row.USR_NM) !== compact(input.holderName)
      )
    ) {
      return unavailable();
    }
    return {
      status: "administrative_action",
      message: "행정처분 정보가 있어 관리자가 추가로 확인해요.",
      details: rows.map((row) =>
        [row!.PADM_DI_NM, row!.QF_GRADE_NM, row!.REMK]
          .map(safeText).filter(Boolean).join(" · ")
      ).filter(Boolean),
    };
  }
  // Missing/changed result fields must never become a misleading 'not found'.
  if (!Array.isArray(data.resultList)) return unavailable();
  if (data.resultList.length === 0) {
    return {
      status: "not_found",
      message: "입력한 정보와 일치하는 자격증을 찾지 못했어요.",
      details: [],
    };
  }
  const matches = data.resultList.map(record).filter((row) => {
    if (
      !row || compact(row.USR_NM) !== compact(input.holderName) ||
      String(row.QF_NO ?? "").trim() !== input.credentialNumber
    ) return false;
    const hasCode = row.ITG_DIV_CD != null && row.ITG_DIV_CD !== "";
    const hasGrade = row.QF_GRADE_NM != null && row.QF_GRADE_NM !== "";
    return (hasCode || hasGrade) &&
      (!hasCode || row.ITG_DIV_CD === input.qualificationCode) &&
      (!hasGrade ||
        compact(row.QF_GRADE_NM) ===
          compact(qualifications[input.qualificationCode]));
  });
  if (matches.length === 0) return unavailable();
  return {
    status: "matched",
    message:
      "공단에서 자격증 정보가 확인됐어요. 최종 승인은 서류 심사 후 안내해요.",
    details: matches.map((row) =>
      [row!.QF_GRADE_NM, row!.QF_ITM_NM, row!.SATR_EFC_YY, row!.AQ_DT]
        .map(safeText).filter(Boolean).join(" · ")
    ),
  };
}

export async function lookupCredential(
  input: CredentialInput,
  request: typeof fetch = fetch,
): Promise<CredentialResult> {
  const origin = "https://sqms.kspo.or.kr";
  const page = `${origin}/license/licenseTrueCheck.kspo`;
  const signal = AbortSignal.timeout(12000);
  try {
    const initial = await request(page, { signal, redirect: "error" });
    if (!initial.ok) return unavailable();
    const cookies = initial.headers.getSetCookie().map((cookie) =>
      cookie.split(";", 1)[0]
    ).join("; ");
    // Drain the response without parsing or keeping the page in memory.
    await initial.body?.cancel();
    const response = await request(`${origin}/license/docTrueCheckActJs.kspo`, {
      method: "POST",
      signal,
      redirect: "error",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
        "X-Requested-With": "XMLHttpRequest",
        "Referer": page,
        ...(cookies ? { Cookie: cookies } : {}),
      },
      body: new URLSearchParams({
        MENU_ID: "",
        CERTI_DIV_CD: "5",
        APL_NO1: "",
        APL_NO2: "",
        QF_NO: input.credentialNumber,
        SRCH_USR_NM: input.holderName,
        ITG_DIV_CD: input.qualificationCode,
      }),
    });
    if (!response.ok) {
      await response.body?.cancel();
      return unavailable();
    }
    const reader = response.body?.getReader();
    if (!reader) return unavailable();
    const chunks: Uint8Array[] = [];
    let size = 0;
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > 128 * 1024) {
        await reader.cancel();
        return unavailable();
      }
      chunks.push(value);
    }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.length;
    }
    return parseKspoResponse(
      JSON.parse(new TextDecoder().decode(bytes)),
      input,
    );
  } catch {
    return unavailable();
  }
}
