"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { clerkUserIdSchema } from "@/lib/money-schema";

/** Finds a viewer by Clerk id only (architecture § 14.2): never by email or name. */
export function ViewerLookup({ initialId = "" }: { initialId?: string }) {
  const router = useRouter();
  const [userId, setUserId] = useState(initialId);
  const [error, setError] = useState<string | null>(null);

  function handleSubmit(event: React.FormEvent) {
    event.preventDefault();
    const parsed = clerkUserIdSchema.safeParse(userId);
    if (!parsed.success) {
      setError(parsed.error.issues[0]?.message ?? "Enter a Clerk user id");
      return;
    }
    setError(null);
    router.push(`/viewers/${parsed.data}`);
  }

  return (
    <form onSubmit={handleSubmit} className="card flex flex-col gap-4 p-6">
      <div className="field-group">
        <Label htmlFor="viewer-id" className="field-group__label">
          Clerk user id
        </Label>
        <div className="flex flex-wrap items-center gap-2">
          <Input
            id="viewer-id"
            value={userId}
            onChange={(event) => setUserId(event.target.value)}
            placeholder="user_…"
            autoComplete="off"
            spellCheck={false}
            className="w-full max-w-[420px] font-mono text-mono"
          />
          <Button type="submit">Look up</Button>
        </div>
        <p className="field-group__helper">The id in the Account row of a support email.</p>
        {error && <p className="field-group__helper field-group__helper--error">{error}</p>}
      </div>
    </form>
  );
}
