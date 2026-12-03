"use client";

import { RouteErrorCard } from "@/components/shell/route-error-card";

export default function MoneyError({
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
      breadcrumbs={[{ label: "Money" }]}
      parentHref="/"
      parentLabel="Dashboard"
      context="the money settings"
    />
  );
}
