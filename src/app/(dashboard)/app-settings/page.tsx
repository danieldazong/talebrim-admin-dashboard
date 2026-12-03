import { AppSettingsScreen } from "@/components/app-settings/app-settings-screen";
import { PageHeader } from "@/components/shell/page-header";
import { QueryErrorCard } from "@/components/shell/query-error-card";
import { getAppConfig } from "@/lib/money-queries";
import { serverSupabase } from "@/lib/server-supabase";

export default async function AppSettingsPage() {
  const config = await getAppConfig(await serverSupabase());

  if (!config.ok) {
    return (
      <div className="flex flex-col gap-6">
        <PageHeader breadcrumbs={[{ label: "App settings" }]} title="App settings" />
        <div className="max-w-[720px]">
          <QueryErrorCard message={config.error} kind={config.kind} retryHref="/app-settings" />
        </div>
      </div>
    );
  }

  return <AppSettingsScreen config={config.data} />;
}
