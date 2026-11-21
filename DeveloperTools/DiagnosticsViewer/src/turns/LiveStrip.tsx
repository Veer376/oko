import { useEffect, useRef, useState } from 'react';
import type { TurnRecord } from '../types';
import { liveTurnState, seconds } from './model';

/**
 * Thin live status strip shown at the top of Overview, Turns, and Turn pages while a turn is running.
 * Displays stage, current step, and ticking elapsed time, then briefly notes completion when the turn ends.
 */
export function LiveStrip({
  turn, question, hideText, activeTurnId, onOpen,
}: {
  turn: TurnRecord | null;
  question: string | null;
  hideText: boolean;
  activeTurnId: string | null;
  onOpen: (id: string) => void;
}) {
  const [clock, setClock] = useState(() => Date.now());
  const [finishedId, setFinishedId] = useState<string | null>(null);
  const prevIdRef = useRef<string | null>(null);

  useEffect(() => {
    const prev = prevIdRef.current;
    prevIdRef.current = turn?.id ?? null;
    if (prev && !turn) {
      setFinishedId(prev);
      const timer = window.setTimeout(() => setFinishedId(null), 3_500);
      return () => window.clearTimeout(timer);
    }
    if (turn) setFinishedId(null);
  }, [turn?.id]);

  useEffect(() => {
    if (!turn) return;
    setClock(Date.now());
    const timer = window.setInterval(() => setClock(Date.now()), 250);
    return () => window.clearInterval(timer);
  }, [turn?.id]);

  if (!turn) {
    if (!finishedId) return null;
    return (
      <div className="obs-live obs-live--done" role="status" aria-live="polite">
        <span className="obs-live__dot obs-live__dot--done" aria-hidden="true" />
        <strong>Finished</strong>
        <span className="obs-live__stage">Added to Turns</span>
        {activeTurnId !== finishedId && (
          <a
            href={`#/turn/${finishedId}`}
            className="obs-live__link"
            onClick={e => { e.preventDefault(); onOpen(finishedId); }}
          >
            Open turn
          </a>
        )}
      </div>
    );
  }

  const live = liveTurnState(turn, clock);
  const preview = !hideText && question
    ? (question.length > 56 ? `${question.slice(0, 55).trimEnd()}…` : question)
    : null;
  const clickable = activeTurnId !== turn.id;

  const content = (
    <>
      <span className="obs-live__dot" aria-hidden="true" />
      <strong>Running</strong>
      <span className="obs-live__stage">{live.stage}</span>
      {live.step && <span className="obs-live__step">· {live.step}</span>}
      {preview && <span className="obs-live__q">“{preview}”</span>}
      <span className="obs-live__time">{seconds(live.elapsedMS)}</span>
      <span className="obs-live__line" aria-hidden="true" />
    </>
  );

  if (clickable) {
    return (
      <a
        href={`#/turn/${turn.id}`}
        className="obs-live obs-live--clickable"
        role="status"
        aria-live="off"
        onClick={e => { e.preventDefault(); onOpen(turn.id); }}
      >
        {content}
      </a>
    );
  }

  return (
    <div className="obs-live" role="status" aria-live="off">
      {content}
    </div>
  );
}
