"use client";

import { RouteErrorCard } from "@/components/shell/route-error-card";

export default function AppSettingsError({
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
      breadcrumbs={[{ label: "App settings" }]}
      parentHref="/"
      parentLabel="Dashboard"
      context="the app settings"
    />
  );
}
