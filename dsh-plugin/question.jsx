import React, { useRef, useState } from 'react';
import { questionsFor } from './controls';

export default function Question({ pending }) {
  const questions = questionsFor(pending.request);
  const [index, setIndex] = useState(0),
    [answers, setAnswers] = useState({});
  const [error, setError] = useState(''),
    [busy, setBusy] = useState(false);
  const sending = useRef(false);
  const q = questions[index];
  if (!q) return <div role="alert">没有可显示的问题，请在原客户端查看。</div>;
  const value = answers[q.id] || { ids: [], text: '' };
  const update = (change) => setAnswers({ ...answers, [q.id]: { ...value, ...change } });
  const select = (id) =>
    update(
      q.multi
        ? { ids: value.ids.includes(id) ? value.ids.filter((i) => i !== id) : [...value.ids, id] }
        : { ids: [id], text: '' },
    );
  const complete = !!(value.ids.length || value.text.trim());
  const last = index === questions.length - 1;
  async function submit(skip) {
    if (sending.current || (!skip && !complete)) return;
    if (!skip && !last) return setIndex(index + 1);
    sending.current = true;
    setBusy(true);
    setError('');
    try {
      await pending.reply(skip ? { dismissed: true } : { answers });
    } catch (e) {
      setError(e.message);
    } finally {
      sending.current = false;
      setBusy(false);
    }
  }
  return (
    <section
      className="ac-question ac-tools"
      aria-label="问题"
      onKeyDown={(e) => {
        if (e.nativeEvent.isComposing || busy) return;
        if (e.target.tagName !== 'INPUT' && /^[1-9]$/.test(e.key) && q.options[+e.key - 1]) {
          e.preventDefault();
          select(q.options[+e.key - 1].id);
        }
        e.stopPropagation();
      }}
    >
      <small>
        问题 {questions.length > 1 && index + 1 + ' / ' + questions.length} {q.multi && '· 可多选'}
      </small>
      <strong>{q.title}</strong>
      {q.body && <div>{q.body}</div>}
      <div className="ac-answers">
        {q.options.map((o, i) => (
          <button
            type="button"
            key={o.id}
            disabled={busy}
            aria-pressed={value.ids.includes(o.id)}
            onClick={() => select(o.id)}
          >
            <kbd>{value.ids.includes(o.id) ? '✓' : i + 1}</kbd>
            <span>
              {o.label}
              {o.description && <small>{o.description}</small>}
            </span>
          </button>
        ))}
      </div>
      <div className="ac-bar">
        {q.other && (
          <input
            type={q.secret ? 'password' : 'text'}
            disabled={busy}
            autoComplete="off"
            placeholder={q.placeholder}
            aria-label="自行填写回复"
            value={value.text}
            onChange={(e) => update({ text: e.target.value, ...(!q.multi && { ids: [] }) })}
            onKeyDown={(e) => {
              if (!e.nativeEvent.isComposing && e.key === 'Enter') {
                e.preventDefault();
                submit(false);
              }
            }}
          />
        )}
        {!!index && (
          <button disabled={busy} onClick={() => setIndex(index - 1)}>
            上一题
          </button>
        )}
        <button disabled={busy} onClick={() => submit(true)}>
          跳过
        </button>
        <button className="ac-primary" disabled={busy || !complete} onClick={() => submit(false)}>
          {busy ? '提交中…' : last ? '发送' : '下一题'}
        </button>
      </div>
      {error && <div role="alert">{error}</div>}
    </section>
  );
}
