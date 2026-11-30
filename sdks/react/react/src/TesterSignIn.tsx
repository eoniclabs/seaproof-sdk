import type { SeaproofClient, Tester } from "@seaproof/core";
import { useId, useState, type FormEvent } from "react";

/**
 * Sign in as tester (test environments only): an e-mail code ties reports to the person, whatever
 * test account the app uses, so the team's rules for their group apply.
 */
export function TesterSignIn({ client, onDone }: { client: SeaproofClient; onDone: (tester: Tester | null) => void }) {
  const id = useId();
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [sent, setSent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    setError(null);
    setBusy(true);
    try {
      if (!sent) {
        await client.requestTesterCode?.(email.trim());
        setSent(true);
      } else {
        const tester = await client.signInTester?.(email.trim(), code.trim());
        onDone(tester ?? null);
      }
    } catch (e) {
      setError(sent ? "That code did not work. Check it, or ask for a new one." : e instanceof Error ? e.message : "Something went wrong.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="seaproof-tester" onSubmit={(e) => void submit(e)} noValidate>
      <p className="seaproof-note">
        Sign in with your own e-mail address, so the team knows who reported, even on a shared test account.
      </p>
      <label className="seaproof-field" htmlFor={`${id}-email`}>
        E-mail
        <input
          id={`${id}-email`}
          type="email"
          autoComplete="email"
          value={email}
          disabled={sent || busy}
          onChange={(e) => setEmail(e.target.value)}
          required
        />
      </label>
      {sent && (
        <>
          <p className="seaproof-note" role="status">
            If {email.trim()} may test this app, a six-digit code is on its way.
          </p>
          <label className="seaproof-field" htmlFor={`${id}-code`}>
            Code
            <input
              id={`${id}-code`}
              type="text"
              inputMode="numeric"
              autoComplete="one-time-code"
              maxLength={6}
              value={code}
              disabled={busy}
              onChange={(e) => setCode(e.target.value.replace(/\D/g, ""))}
              required
            />
          </label>
        </>
      )}
      {error && (
        <p className="seaproof-error" role="alert">
          {error}
        </p>
      )}
      <div className="seaproof-tester-actions">
        <button type="button" className="seaproof-link" onClick={() => (sent ? setSent(false) : onDone(null))}>
          {sent ? "Use another address" : "Cancel"}
        </button>
        <button
          type="submit"
          className="seaproof-button seaproof-primary"
          disabled={busy || (!sent && !email.includes("@")) || (sent && code.length !== 6)}
        >
          {sent ? "Sign in" : "Send code"}
        </button>
      </div>
    </form>
  );
}
