import { AppSettingsScreen } from "@/components/app-settings/app-settings-screen";
import { PageHeader } from "@/components/shell/page-header";
import { QueryErrorCard } from "@/components/shell/query-error-card";
import type { DbErrorKind } from "@/lib/db-errors";
import { getAppConfig } from "@/lib/money-queries";
import { getCommentSettings } from "@/lib/moderation-queries";
import { serverSupabase } from "@/lib/server-supabase";

function FailedRead({ message, kind }: { message: string; kind: DbErrorKind }) {
  return (
    <div className="flex flex-col gap-6">
      <PageHeader breadcrumbs={[{ label: "App settings" }]} title="App settings" />
      <div className="max-w-[720px]">
        <QueryErrorCard message={message} kind={kind} retryHref="/app-settings" />
      </div>
    </div>
  );
}

export default async function AppSettingsPage() {
  const client = await serverSupabase();
  const [config, comments] = await Promise.all([
    getAppConfig(client),
    getCommentSettings(client),
  ]);

  // One form saves both, so neither half renders without the other.
  if (!config.ok) return <FailedRead message={config.error} kind={config.kind} />;
  if (!comments.ok) return <FailedRead message={comments.error} kind={comments.kind} />;

  return <AppSettingsScreen config={config.data} comments={comments.data} />;
}
