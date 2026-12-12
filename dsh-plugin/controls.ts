// JSON dictionaries can be reordered by the Swift bridge. The approval shown to a
// user and the request still pending on the Agent must represent the same fields.
export function approvalIdentity(request: Record<string, unknown>): string {
  return JSON.stringify(request, (_key, value) => {
    if (!value || typeof value !== 'object' || Array.isArray(value)) return value;
    return Object.fromEntries(
      Object.keys(value)
        .sort()
        .map((key) => [key, value[key]]),
    );
  });
}

// Match the same approval choices the original client offers for each provider.
export function approvalFor(provider: string, frame: any) {
  if (!['approval', 'question'].includes(frame.kind) || frame.status !== 'pending') return null;
  const r = frame.request ?? {};
  return {
    id: frame.interaction_id,
    kind: frame.kind,
    request: r,
    canApprove: r.can_approve !== false,
    session: ['codex', 'kimi'].includes(provider.replace(/-local$/, '')) && r.session_scope !== false,
    remember: typeof r.remember_label === 'string' && !!r.remember_label,
  };
}

export function decisionFor(
  approval: ReturnType<typeof approvalFor>,
  decision: string,
  scope?: string,
  feedback?: string,
) {
  if (!approval || approval.kind === 'question') throw Error('审批已过期');
  if (decision === 'rejected') return { decision, ...(feedback?.trim() && { feedback: feedback.trim() }) };
  if (decision !== 'approved' || !approval.canApprove) throw Error('当前请求不能批准');
  if (scope && !((scope === 'session' && approval.session) || (scope === 'remember' && approval.remember)))
    throw Error('该审批不支持所选范围');
  return { decision, ...(scope && { scope }) };
}

// The Codex app can emit async questions as agent messages, with replies
// encoded as ordinary user input. They have no JSON-RPC request to resolve.
export function asyncQuestions(turn: any) {
  if (!turn || turn.status !== 'running') return [];
  const rows = [];
  for (let i = turn.items.length - 1; i >= 0; i--) {
    const item = turn.items[i];
    if (item.type === 'user_message' && !item.text?.includes('<send_user_message_question_reply>')) break;
    if (item.delivery !== 'async' || !item.questions?.length || item.type !== 'assistant_message') continue;
    const questions = item.questions.map((q: any, n: number) => ({
      id: JSON.stringify(['request_user_input_async', item.item_id, n]),
      title: q.title,
      options: q.options || [],
      allow_other: true,
    }));
    const answered = new Set<string>();
    for (const later of turn.items.slice(i + 1))
      if (later.type === 'user_message') {
        const payload = later.text?.match(
          /<send_user_message_question_reply>\s*([\s\S]*?)\s*<\/send_user_message_question_reply>/,
        )?.[1];
        try {
          if (payload) for (const r of JSON.parse(payload)) answered.add(r.questionItemId);
        } catch {
          /* ordinary user text */
        }
      }
    const pending = questions.filter((q: any) => !answered.has(q.id));
    if (pending.length)
      rows.unshift({
        kind: 'question',
        status: 'pending',
        interaction_id: 'async:' + item.item_id,
        request: { questions: pending, asyncTurn: turn.turn_id },
      });
  }
  return rows;
}

export function asyncReply(request: any, reply: any) {
  const answers = request.questions.map((q: any) => {
    const value = reply.answers?.[q.id];
    return { questionItemId: q.id, question: q.title, answer: value?.option_id ?? value?.text ?? '' };
  });
  return (
    '<send_user_message_question_reply>\n' +
    JSON.stringify(answers).replace(/</g, '\\u003c') +
    '\n</send_user_message_question_reply>'
  );
}

export function questionsFor(request: any) {
  const questions = Array.isArray(request?.questions) ? request.questions : [];
  return questions.map((q: any, i: number) => ({
    id: String(q.id ?? i),
    title: q.question || q.title || q.header || '问题',
    body: q.body,
    multi: Boolean(q.multi_select ?? q.multiSelect),
    secret: Boolean(q.isSecret ?? q.is_secret),
    other: (q.allow_other ?? q.allowOther ?? true) || !q.options?.length,
    placeholder: q.other_label || q.otherLabel || '或自行填写回复',
    options: (Array.isArray(q.options) ? q.options : []).map((o: any) => ({
      id: String(o.id ?? o.label ?? o.title ?? o),
      label: o.label || o.title || String(o),
      description: o.description,
    })),
  }));
}

export function questionReply(request: any, input: any) {
  if (input?.dismissed === true) return { dismissed: true };
  const questions = questionsFor(request);
  if (!questions.length) throw Error('没有可回答的问题');
  const answers: Record<string, unknown> = Object.create(null);
  for (const q of questions) {
    const value = input?.answers?.[q.id];
    const ids = Array.isArray(value?.ids) ? [...new Set<string>(value.ids)] : [];
    const text = typeof value?.text === 'string' ? value.text.trim() : '';
    if (
      ids.some((id) => !q.options.some((o: any) => o.id === id)) ||
      (!q.multi && ids.length + Number(!!text) > 1) ||
      (text && !q.other) ||
      text.length > 32000 ||
      (!text && !ids.length)
    )
      throw Error('请检查问题的选项或填写回复');
    answers[q.id] =
      q.multi && ids.length
        ? text
          ? { kind: 'multiWithOther', option_ids: ids, other_text: text }
          : { kind: 'multi', option_ids: ids }
        : text
          ? { kind: 'other', text }
          : { kind: 'single', option_id: ids[0] };
  }
  return { answers };
}

export function validateModel(models: { id: string; efforts?: string[] }[], model: string, effort?: string) {
  const choice = models.find((m) => m.id === model);
  if (!choice || (effort !== undefined && !choice.efforts?.includes(effort)))
    throw Error('当前 Agent 不支持所选模型或推理强度');
}
