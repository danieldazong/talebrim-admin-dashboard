"use client";

import { RouteErrorCard } from "@/components/shell/route-error-card";

export default function ModerationError({
  error,
  retry,
}: {
  error: Error & { digest?: string };
  retry: () => void;
}) {
  return (
    <RouteErrorCard
      error={error}
      retry={retry}
      breadcrumbs={[{ label: "Moderation" }]}
      parentHref="/"
      parentLabel="Dashboard"
      context="the moderation queue"
    />
  );
}
