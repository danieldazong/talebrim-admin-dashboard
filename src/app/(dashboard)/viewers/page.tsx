import { PageHeader } from "@/components/shell/page-header";
import { ViewerLookup } from "@/components/viewers/viewer-lookup";

export default function ViewersPage() {
  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        breadcrumbs={[{ label: "Viewer support" }]}
        title="Viewer support"
        subLine="One viewer's coins, unlocks and plan, by Clerk id. No email, name or photo."
      />
      <div className="max-w-[720px]">
        <ViewerLookup />
      </div>
    </div>
  );
}
