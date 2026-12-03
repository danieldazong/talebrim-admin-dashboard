"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import {
  LayoutGrid,
  BookOpen,
  Clapperboard,
  Coins,
  LifeBuoy,
  MessageSquareWarning,
  Settings,
  SlidersHorizontal,
  Tags,
  type LucideIcon,
} from "lucide-react";
import { cn } from "@/lib/utils";

type NavItem = { href: string; label: string; icon: LucideIcon };

const NAV_ITEMS: NavItem[] = [
  { href: "/", label: "Dashboard", icon: LayoutGrid },
  { href: "/series", label: "Series", icon: Clapperboard },
  { href: "/tags", label: "Tags", icon: Tags },
  { href: "/money", label: "Money", icon: Coins },
  { href: "/viewers", label: "Viewer support", icon: LifeBuoy },
  // No count badge: Home carries the count (D14).
  { href: "/moderation", label: "Moderation", icon: MessageSquareWarning },
  { href: "/app-settings", label: "App settings", icon: SlidersHorizontal },
  { href: "/settings", label: "Settings", icon: Settings },
];

/** The read-and-listen app's screens, until D35 removes them. */
const LEGACY_LABEL = "Legacy (read and listen)";
const LEGACY_ITEMS: NavItem[] = [
  { href: "/books", label: "Stories", icon: BookOpen },
];

function isActive(pathname: string, href: string) {
  if (href === "/") return pathname === "/";
  return pathname === href || pathname.startsWith(`${href}/`);
}

function NavLink({ href, label, icon: Icon }: NavItem) {
  const active = isActive(usePathname(), href);

  return (
    <Link
      href={href}
      aria-current={active ? "page" : undefined}
      className={cn(
        "relative flex h-10 items-center gap-3 rounded-md px-3 text-body transition-colors",
        active
          ? "bg-sidebar-active text-white"
          : "text-white/60 hover:bg-white/5 hover:text-white/80",
      )}
    >
      {active && (
        <span className="absolute inset-y-0 left-0 w-0.5 rounded-full bg-primary" />
      )}
      <Icon className="h-4 w-4 shrink-0" aria-hidden="true" />
      <span>{label}</span>
    </Link>
  );
}

export function SidebarNav() {
  return (
    <nav className="flex flex-col gap-6 px-3">
      <div className="flex flex-col gap-2">
        {NAV_ITEMS.map((item) => (
          <NavLink key={item.href} {...item} />
        ))}
      </div>
      <div
        role="group"
        aria-labelledby="nav-legacy"
        className="flex flex-col gap-2"
      >
        <p id="nav-legacy" className="px-3 text-helper text-white/60">
          {LEGACY_LABEL}
        </p>
        {LEGACY_ITEMS.map((item) => (
          <NavLink key={item.href} {...item} />
        ))}
      </div>
    </nav>
  );
}
