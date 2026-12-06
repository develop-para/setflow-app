// Run: node --experimental-strip-types tool/test_trainer_credential.mjs
import assert from 'node:assert/strict';
import { lookupCredential, parseKspoResponse, validateInput } from '../supabase/functions/verify-trainer-credential/kspo.ts';

const input = { holderName: '홍길동', credentialNumber: '00123456', qualificationCode: 'LSC2' };
assert.deepEqual(validateInput(input), input);
for (const bad of [null, [], {}, { ...input, credentialNumber: '123456789' },
  { ...input, credentialNumber: '제00123456호' }, { ...input, holderName: '홍\n길동' },
  { ...input, qualificationCode: '__proto__' }, { ...input, holderName: '가'.repeat(21) }]) {
  assert.equal(validateInput(bad), null);
}
const row = { USR_NM: '홍길동', QF_NO: '00123456', QF_GRADE_NM: '2급 생활스포츠지도사', QF_ITM_NM: '보디빌딩', SATR_EFC_YY: '2025', AQ_DT: '2025-09-01' };
const matched = parseKspoResponse({ resultList: [row], biList: [] }, input);
assert.equal(matched.status, 'matched');
assert.match(matched.details[0], /보디빌딩.*2025-09-01/);
assert.equal(parseKspoResponse({ resultList: [row], biList: null }, input).status, 'matched');
for (const altered of [{ ...row, USR_NM: '다른사람' }, { ...row, QF_NO: '123456' }, { ...row, QF_GRADE_NM: '2급 전문스포츠지도사' },
  { ...row, ITG_DIV_CD: 'PSC2' }, { ...row, ITG_DIV_CD: 'LSC2', QF_GRADE_NM: '2급 전문스포츠지도사' }]) {
  assert.equal(parseKspoResponse({ resultList: [altered] }, input).status, 'unavailable');
}
assert.equal(parseKspoResponse({ resultList: [] }, input).status, 'not_found');
assert.equal(parseKspoResponse({ msgCd: 'ERR_COMM_201', msgTxt: '해당 데이터가 없습니다.' }, input).status, 'not_found');
for (const changed of [null, [], {}, { resultList: null }, { msgCd: 'ERR_COMM_201', msgTxt: '서비스 점검 중' },
  { msgCd: 'ERR_COMM_500', resultList: [] }, { resultList: [row], biList: {} },
  { resultList: [row], biList: [{ USR_NM: '다른사람' }] }]) {
  assert.equal(parseKspoResponse(changed, input).status, 'unavailable');
}
assert.equal(parseKspoResponse({ resultList: [row], biList: [{ USR_NM: '홍길동', PADM_DI_NM: '자격정지' }] }, input).status, 'administrative_action');

let calls = 0;
const result = await lookupCredential(input, async (url, options) => {
  calls++;
  assert.equal(options.redirect, 'error');
  assert.ok(options.signal instanceof AbortSignal);
  if (calls === 1) {
    assert.equal(url, 'https://sqms.kspo.or.kr/license/licenseTrueCheck.kspo');
    return new Response('page', { headers: { 'Set-Cookie': 'SESSION=one; Path=/; HttpOnly' } });
  }
  assert.equal(url, 'https://sqms.kspo.or.kr/license/docTrueCheckActJs.kspo');
  assert.equal(options.method, 'POST');
  assert.equal(options.headers.Cookie, 'SESSION=one');
  assert.equal(options.body.get('QF_NO'), '00123456');
  assert.equal(options.body.get('SRCH_USR_NM'), '홍길동');
  assert.equal(options.body.get('ITG_DIV_CD'), 'LSC2');
  assert.equal(options.body.get('CERTI_DIV_CD'), '5');
  // The actual site returns JSON as text/plain, which must be accepted.
  return new Response(JSON.stringify({ msgCd: 'ERR_COMM_201', msgTxt: '해당 데이터가 없습니다.' }), { headers: { 'Content-Type': 'text/plain; charset=UTF-8' } });
});
assert.equal(calls, 2);
assert.equal(result.status, 'not_found');
for (const response of [new Response('unavailable', { status: 503 }), new Response('<html>maintenance</html>'), new Response('x'.repeat(128 * 1024 + 1))]) {
  let count = 0;
  const outcome = await lookupCredential(input, async () => ++count === 1 ? new Response('page') : response);
  assert.equal(outcome.status, 'unavailable');
}
assert.equal((await lookupCredential(input, async () => { throw new Error('timeout'); })).status, 'unavailable');
console.log('PASS: credential validation, exact matching, administrative action priority, live no-data protocol, cookies, malformed responses and outages');
