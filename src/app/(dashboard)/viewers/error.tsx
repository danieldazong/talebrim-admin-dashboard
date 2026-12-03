"use client";

import { RouteErrorCard } from "@/components/shell/route-error-card";

export default function ViewersError({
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
      breadcrumbs={[{ label: "Viewer support" }]}
      parentHref="/viewers"
      parentLabel="Viewer support"
      context="this viewer"
    />
  );
}
