import { Link } from "@tanstack/react-router";

import { buttonVariants } from "./ui/button";
import { usePageTitle } from "../hooks/use-page-title";

const BACK = {
  campaigns: { to: "/campaigns", label: "Back to campaigns" },
  skills: { to: "/skills", label: "Back to skills" },
} as const;

/** A page that does not exist, or that the person may not read. */
export function NotFound({
  title,
  description = "It may not exist, or you may not have access to it.",
  back = "campaigns",
}: {
  /** The page heading and the tab title, for example "Session not found". */
  title: string;
  description?: string;
  back?: keyof typeof BACK;
}) {
  usePageTitle(title);
  return (
    <section className="flex min-h-[50vh] flex-col items-center justify-center gap-2 text-center">
      <h1 className="text-3xl font-semibold">{title}</h1>
      <p className="text-sm text-muted-foreground">{description}</p>
      <Link
        to={BACK[back].to}
        className={buttonVariants({ className: "mt-4" })}
      >
        {BACK[back].label}
      </Link>
    </section>
  );
}
