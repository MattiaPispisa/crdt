import type { ReactNode } from "react";
import useBaseUrl from "@docusaurus/useBaseUrl";
import useDocusaurusContext from "@docusaurus/useDocusaurusContext";

import styles from "./styles.module.css";

const appsRoot = "https://github.com/MattiaPispisa/crdt/blob/main/apps/";

const apps = {
  greyhound: {
    title: "In Greyhound Markdown",
    logo: "/images/greyhound_markdown_logo.png",
    urlField: "greyhoundUrl",
  },
  ninja: {
    title: "In Ninja Greyhound",
    logo: "/images/ninja_greyhound_logo.png",
    urlField: "ninjaGreyhoundUrl",
  },
};

/**
 * A box that shows how a demo app uses the feature of the page: a short text or
 * snippet, a link to the live app and one to the source.
 *
 * `app` is Greyhound Markdown (`greyhound`) or Ninja Greyhound (`ninja`).
 * `source` is a path under `apps/`.
 */
export default function Greyhound({
  app = "greyhound",
  title = apps[app].title,
  source,
  children,
}: {
  app?: keyof typeof apps;
  title?: string;
  source?: string;
  children: ReactNode;
}): ReactNode {
  const { siteConfig } = useDocusaurusContext();
  const { logo, urlField } = apps[app];
  const appUrl = siteConfig.customFields?.[urlField] as string;
  const logoUrl = useBaseUrl(logo);

  return (
    <aside className={styles.greyhound}>
      <header className={styles.header}>
        <img
          className={styles.logo}
          src={logoUrl}
          alt=""
          width={36}
          height={36}
        />
        <span className={styles.title}>{title}</span>
        <span className={styles.links}>
          <a href={appUrl} target="_blank" rel="noopener noreferrer">
            Try it live ↗
          </a>
          {source && (
            <a
              href={`${appsRoot}${source}`}
              target="_blank"
              rel="noopener noreferrer"
            >
              Source ↗
            </a>
          )}
        </span>
      </header>
      <div className={styles.body}>{children}</div>
    </aside>
  );
}
