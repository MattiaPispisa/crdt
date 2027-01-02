import type { ReactNode } from "react";
import clsx from "clsx";
import Link from "@docusaurus/Link";
import useBaseUrl from "@docusaurus/useBaseUrl";
import useDocusaurusContext from "@docusaurus/useDocusaurusContext";
import Layout from "@theme/Layout";
import Heading from "@theme/Heading";
import CodeBlock from "@theme/CodeBlock";

import { CoverageBadges } from "../components/PackageCoverage";
import { recipeFile, useRecipe } from "../components/Recipe/data";
import styles from "./index.module.css";

type Card = {
  icon: string;
  title: string;
  description: string;
  to: string;
};

const features: Omit<Card, "to">[] = [
  {
    icon: "📴",
    title: "Offline first",
    description:
      "Every edit is applied locally at once. It reaches the other peers when a connection exists.",
  },
  {
    icon: "🔀",
    title: "No conflicts to solve",
    description:
      "Concurrent edits merge on their own, and every peer converges on the same state.",
  },
  {
    icon: "✍️",
    title: "Text that stays readable",
    description:
      "Fugue keeps the text of two people apart, and Peritext merges their formats.",
  },
  {
    icon: "↩️",
    title: "Undo your own edits",
    description:
      "An undo takes back what you did, and leaves everyone else's work alone.",
  },
  {
    icon: "🧩",
    title: "Plugs into your stack",
    description:
      "Hive, SQLite or Drift on the device. Sync with Dart Frog, Serverpod, a relay or peer-to-peer.",
  },
  {
    icon: "🎯",
    title: "Pure Dart",
    description:
      "One engine on the VM, in Flutter on every platform, and on the web.",
  },
];

const useCases: Card[] = [
  {
    icon: "📝",
    title: "Collaborative text",
    description: "Notes and documents that people type into together.",
    to: "/docs/use-cases/collaborative-text",
  },
  {
    icon: "🅱️",
    title: "Rich text",
    description: "Bold, links, headings, images — up to a full Quill editor.",
    to: "/docs/use-cases/rich-text",
  },
  {
    icon: "📋",
    title: "Lists",
    description: "Ordered lists, and lists you reorder by drag and drop.",
    to: "/docs/use-cases/lists",
  },
  {
    icon: "🏷️",
    title: "Maps, sets and values",
    description: "Keys, tags and flags, with add-wins semantics.",
    to: "/docs/use-cases/maps-sets-values",
  },
  {
    icon: "🌳",
    title: "Nested data",
    description: "Trees of handlers: documents, boards, canvases.",
    to: "/docs/use-cases/containers",
  },
  {
    icon: "📦",
    title: "Aggregates",
    description: "Domain objects built from events.",
    to: "/docs/use-cases/aggregates",
  },
];

const connectors: Card[] = [
  {
    icon: "💾",
    title: "Persistence",
    description: "Hive · SQLite · Drift",
    to: "/docs/connectors/persistence",
  },
  {
    icon: "📱",
    title: "Flutter",
    description: "Widgets · text fields · Quill",
    to: "/docs/connectors/flutter",
  },
  {
    icon: "🔌",
    title: "Sync",
    description: "Dart Frog · Serverpod · relay · peer-to-peer",
    to: "/docs/connectors/sync",
  },
];

// The conflict of the two-peers recipe: code that CI compiles and runs.
function useHeroSnippet(): string {
  const merge = recipeFile(useRecipe("two-peers"), "main.dart").regions.merge;
  if (merge === undefined) {
    throw new Error('Recipe "two-peers", file "main.dart": no region "merge".');
  }
  return merge;
}

function Hero() {
  const { siteConfig } = useDocusaurusContext();
  const greyhoundUrl = siteConfig.customFields?.greyhoundUrl as string;
  const snippet = useHeroSnippet();
  return (
    <header className={styles.hero}>
      <div className={clsx("container", styles.heroInner)}>
        <div className={styles.heroText}>
          <p className={styles.eyebrow}>Conflict-free Replicated Data Types</p>
          <Heading as="h1" className={styles.heroTitle}>
            Collaborative, local-first apps in <span>Dart</span> and{" "}
            <span>Flutter</span>
          </Heading>
          <p className={styles.heroSubtitle}>
            Every user edits their own copy, even offline. When the copies meet,
            they merge on their own, and everyone sees the same result.
          </p>
          <div className={styles.heroButtons}>
            <Link
              className="button button--primary button--lg"
              to="/docs/getting-started"
            >
              Get started
            </Link>
            <Link
              className="button button--secondary button--outline button--lg"
              href={greyhoundUrl}
            >
              ▶ Live demo
            </Link>
          </div>
          <CodeBlock language="sh" className={styles.install}>
            dart pub add crdt_lf
          </CodeBlock>
        </div>
        <div className={styles.heroCode}>
          <CodeBlock language="dart" title="main.dart">
            {snippet}
          </CodeBlock>
        </div>
      </div>
    </header>
  );
}

function CardGrid({ cards, columns }: { cards: Card[]; columns: number }) {
  return (
    <div
      className={styles.grid}
      style={{ ["--columns" as string]: columns }}
    >
      {cards.map((card) => (
        <Link key={card.to} to={card.to} className={styles.card}>
          <span className={styles.cardIcon} aria-hidden>
            {card.icon}
          </span>
          <Heading as="h3" className={styles.cardTitle}>
            {card.title}
          </Heading>
          <p className={styles.cardDescription}>{card.description}</p>
        </Link>
      ))}
    </div>
  );
}

function Features() {
  return (
    <section className={styles.section}>
      <div className="container">
        <div className={styles.features}>
          {features.map((feature) => (
            <div key={feature.title} className={styles.feature}>
              <span className={styles.cardIcon} aria-hidden>
                {feature.icon}
              </span>
              <Heading as="h3" className={styles.cardTitle}>
                {feature.title}
              </Heading>
              <p className={styles.cardDescription}>{feature.description}</p>
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}

const proofs = [
  "Every handler passes one shared convergence suite, on random edits.",
  "The suite is checked against handlers broken on purpose.",
  "Most pure Dart packages are also tested in Chrome.",
  "Every recipe on this site is checked by a test in CI.",
];

function Trust() {
  return (
    <section className={clsx(styles.section, styles.sectionAlt)}>
      <div className={clsx("container", styles.trust)}>
        <div>
          <Heading as="h2">Built to be trusted</Heading>
          <p>
            Peers that receive the same edits read the same data, whatever the
            order and however long they stayed offline. The handlers check that
            promise on random edits, and every published package is tested in
            CI and shows its coverage.
          </p>
          <div className={styles.heroButtons}>
            <Link className="button button--primary" to="/docs/trust">
              Can you trust it?
            </Link>
          </div>
        </div>
        <div className={styles.trustPanel}>
          <ul className={styles.proofs}>
            {proofs.map((proof) => (
              <li key={proof}>{proof}</li>
            ))}
          </ul>
          <CoverageBadges
            only={[
              "hlc_dart",
              "crdt_lf",
              "crdt_lf_persistence",
              "crdt_socket_sync",
              "crdt_lf_flutter",
            ]}
          />
        </div>
      </div>
    </section>
  );
}

const demoApps = [
  {
    name: "Greyhound Markdown",
    mode: "relay",
    description: "A server stores and forwards the edits, without reading them.",
    urlField: "greyhoundUrl",
    screenshot: "/images/greyhound_editor.png",
    logo: "/images/greyhound_markdown_logo_small.png",
  },
  {
    name: "Ninja Greyhound",
    mode: "peer-to-peer",
    description: "No account, and no document on a server.",
    moreUrl: "/docs/connectors/sync/peer-to-peer#what-each-party-sees",
    moreLabel: "What others see",
    urlField: "ninjaGreyhoundUrl",
    screenshot: "/images/ninja_greyhound_editor.png",
    logo: "/images/ninja_greyhound_logo_small.png",
  },
];

function DemoApp({ app }: { app: (typeof demoApps)[number] }) {
  const { siteConfig } = useDocusaurusContext();
  const url = siteConfig.customFields?.[app.urlField] as string;
  return (
    <div className={styles.demoApp}>
      <img
        className={styles.demoImage}
        src={useBaseUrl(app.screenshot)}
        alt={`${app.name} editor with its preview`}
        width={900}
        height={800}
        loading="lazy"
      />
      <div className={styles.demoName}>
        <img
          src={useBaseUrl(app.logo)}
          alt=""
          width={96}
          height={96}
          loading="lazy"
        />
        <div>
          <Heading as="h3" className={styles.cardTitle}>
            {app.name}
          </Heading>
          <span className={styles.demoMode}>{app.mode}</span>
        </div>
      </div>
      <p className={styles.cardDescription}>
        {app.description}
        {app.moreUrl && (
          <>
            {" "}
            <Link to={app.moreUrl}>{app.moreLabel}</Link>.
          </>
        )}
      </p>
      <Link className="button button--primary" href={url}>
        Open {app.name}
      </Link>
    </div>
  );
}

function Demo() {
  const { siteConfig } = useDocusaurusContext();
  const examplesUrl = siteConfig.customFields?.examplesUrl as string;
  return (
    <section className={clsx(styles.section, styles.sectionAlt)}>
      <div className="container">
        <Heading as="h2" className={styles.sectionTitle}>
          See it working
        </Heading>
        <p className={styles.sectionSubtitle}>
          The same collaborative markdown editor, in two versions. Open one on
          two devices, join the same room and type together: no install needed.
        </p>
        <div className={styles.demo}>
          {demoApps.map((app) => (
            <DemoApp key={app.name} app={app} />
          ))}
        </div>
        <div className={styles.demoMore}>
          <Link className="button button--secondary" href={examplesUrl}>
            Flutter examples
          </Link>
        </div>
      </div>
    </section>
  );
}

const roadmapColumns = [
  {
    title: "To do",
    status: styles.statusTodo,
    description: "Ideas and requests, waiting for their turn.",
  },
  {
    title: "In progress",
    status: styles.statusDoing,
    description: "What is being built right now.",
  },
  {
    title: "Done",
    status: styles.statusDone,
    description: "Shipped, and released on pub.dev.",
  },
];

function Roadmap() {
  const { siteConfig } = useDocusaurusContext();
  const projectUrl = siteConfig.customFields?.projectUrl as string;
  return (
    <section className={clsx(styles.section, styles.sectionAlt)}>
      <div className={clsx("container", styles.roadmap)}>
        <div className={styles.roadmapText}>
          <span className={styles.roadmapIcon} aria-hidden>
            🗺️
          </span>
          <Heading as="h2">Roadmap</Heading>
          <p>
            Where the project is going. The board shows what is done, what is
            in progress and what comes next, for every package. Missing
            something? Ask for it in an issue: requests go on the board too.
          </p>
          <div className={styles.heroButtons}>
            <Link className="button button--primary" href={projectUrl}>
              Open the roadmap
            </Link>
            <Link
              className="button button--secondary"
              href="https://github.com/MattiaPispisa/crdt/issues/new/choose"
            >
              Propose a feature
            </Link>
          </div>
        </div>
        <Link className={styles.board} href={projectUrl} aria-label="Roadmap board">
          {roadmapColumns.map((column) => (
            <div key={column.title} className={styles.boardColumn}>
              <span className={styles.boardTitle}>
                <span className={clsx(styles.status, column.status)} />
                {column.title}
              </span>
              <span className={styles.boardCard}>{column.description}</span>
              <span className={clsx(styles.boardCard, styles.boardCardGhost)} />
            </div>
          ))}
        </Link>
      </div>
    </section>
  );
}

export default function Home(): ReactNode {
  const { siteConfig } = useDocusaurusContext();
  return (
    <Layout title="Local-first CRDTs for Dart and Flutter" description={siteConfig.tagline}>
      <Hero />
      <main>
        <Features />
        <Trust />
        <section className={styles.section}>
          <div className="container">
            <Heading as="h2" className={styles.sectionTitle}>
              What do your users edit?
            </Heading>
            <p className={styles.sectionSubtitle}>
              Pick the handler that matches the data. Each one has its own
              merge rules.
            </p>
            <CardGrid cards={useCases} columns={3} />
          </div>
        </section>
        <Demo />
        <section className={styles.section}>
          <div className="container">
            <Heading as="h2" className={styles.sectionTitle}>
              Connect it
            </Heading>
            <p className={styles.sectionSubtitle}>
              Keep it on the device, put it on screen, send it to the other
              peers.
            </p>
            <CardGrid cards={connectors} columns={3} />
            <p className={styles.more}>
              <Link to="/docs/packages">All packages →</Link>
            </p>
          </div>
        </section>
        <Roadmap />
      </main>
    </Layout>
  );
}
