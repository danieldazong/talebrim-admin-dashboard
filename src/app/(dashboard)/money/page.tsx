import { MoneyScreen } from "@/components/money/money-screen";
import { PageHeader } from "@/components/shell/page-header";
import { QueryErrorCard } from "@/components/shell/query-error-card";
import { getAppConfig, getCoinPacks, getRewardTasks } from "@/lib/money-queries";
import { serverSupabase } from "@/lib/server-supabase";

export default async function MoneyPage() {
  const client = await serverSupabase();
  const [config, packs, tasks] = await Promise.all([
    getAppConfig(client),
    getCoinPacks(client),
    getRewardTasks(client),
  ]);

  // A failed read is never an empty table ("A failed read must not become a
  // confident lie"): the screen shows the failure, not "No coin packs yet".
  if (!config.ok || !packs.ok || !tasks.ok) {
    const failed = [config, packs, tasks].find((result) => !result.ok);
    return (
      <div className="flex flex-col gap-6">
        <PageHeader breadcrumbs={[{ label: "Money" }]} title="Money" />
        <div className="max-w-[720px]">
          {failed && !failed.ok && (
            <QueryErrorCard message={failed.error} kind={failed.kind} retryHref="/money" />
          )}
        </div>
      </div>
    );
  }

  return <MoneyScreen config={config.data} packs={packs.data} tasks={tasks.data} />;
}
