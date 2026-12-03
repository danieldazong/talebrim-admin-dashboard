"use client";

import { RouteErrorCard } from "@/components/shell/route-error-card";

export default function TagsError({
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
      breadcrumbs={[{ label: "Tags" }]}
      parentHref="/"
      parentLabel="Dashboard"
      context="your tags"
    />
  );
}
