import { posix } from "node:path";
import { fileURLToPath } from "node:url";
import { defineConfig } from "vitepress";

const repo = "https://github.com/BlockoutGames/playthrough";
const site = "https://blockoutgames.github.io/playthrough/";
const description = "Unit, integration and end-to-end tests for Roblox games.";

export default defineConfig({
	title: "Playthrough",
	description,
	base: "/playthrough/",
	// The pages are the Markdown in docs/; this folder holds only the site's tooling and images.
	srcDir: "../docs",
	vite: {
		publicDir: fileURLToPath(new URL("../public", import.meta.url)),
		// The pages import vue from docs/, which has no node_modules: take it from this folder.
		resolve: {
			alias: [
				{ find: /^vue$/, replacement: fileURLToPath(new URL("../node_modules/vue/dist/vue.runtime.esm-bundler.js", import.meta.url)) },
				{
					find: /^vue\/server-renderer$/,
					replacement: fileURLToPath(new URL("../node_modules/vue/server-renderer/index.mjs", import.meta.url)),
				},
			],
		},
	},
	cleanUrls: true,
	lastUpdated: true,
	// README.md is the folder's index on GitHub; the site has its own home page.
	srcExclude: ["README.md"],
	// Link previews (Discord, X, Slack, iMessage...): the Open Graph and X card tags, and the orange
	// Discord shows beside the embed.
	head: [
		["link", { rel: "icon", href: "/playthrough/logo.png" }],
		["meta", { name: "theme-color", content: "#ff7a00" }],
		["meta", { property: "og:type", content: "website" }],
		["meta", { property: "og:site_name", content: "Playthrough" }],
		["meta", { property: "og:image", content: `${site}og.png` }],
		["meta", { property: "og:image:width", content: "1200" }],
		["meta", { property: "og:image:height", content: "630" }],
		["meta", { property: "og:image:alt", content: "Playthrough: tests for Roblox games" }],
		["meta", { name: "twitter:card", content: "summary_large_image" }],
		["meta", { name: "twitter:image", content: `${site}og.png` }],
	],
	// Each page's own title, description and address in its preview.
	transformHead({ pageData, title }) {
		const page = pageData.relativePath.replace(/(^|\/)index\.md$/, "$1").replace(/\.md$/, "");
		const text = pageData.frontmatter.description || pageData.description || description;
		return [
			["meta", { property: "og:title", content: title }],
			["meta", { property: "og:description", content: text }],
			["meta", { property: "og:url", content: site + page }],
			["meta", { name: "twitter:title", content: title }],
			["meta", { name: "twitter:description", content: text }],
			["link", { rel: "canonical", href: site + page }],
		];
	},
	markdown: {
		config(md) {
			// Links out of docs/ (../../packages/... from a page in a folder) point at the file on GitHub.
			const open = md.renderer.rules.link_open ?? ((t, i, o, _e, s) => s.renderToken(t, i, o));
			md.renderer.rules.link_open = (tokens, i, options, env, self) => {
				const href = tokens[i].attrGet("href");
				if (href && !/^[a-z]+:|^[#/]/.test(href)) {
					const resolved = posix.normalize(posix.join(posix.dirname(env.relativePath ?? ""), href));
					if (resolved.startsWith("../")) {
						const kind = /\.[a-z]+(#.*)?$/.test(resolved) ? "blob" : "tree";
						tokens[i].attrSet("href", `${repo}/${kind}/main/${resolved.slice(3)}`);
					}
				}
				return open(tokens, i, options, env, self);
			};
		},
	},
	themeConfig: {
		// The play button and gear are white in logo.png, for dark backgrounds.
		logo: { light: "/logo-light.png", dark: "/logo.png", alt: "Playthrough" },
		search: { provider: "local" },
		editLink: { pattern: `${repo}/edit/main/docs/:path`, text: "Edit this page on GitHub" },
		socialLinks: [{ icon: "github", link: repo }],
		footer: { message: "Released under the MIT License.", copyright: "Blockout Games" },
		nav: [
			{ text: "Guide", link: "/guide/getting-started" },
			{ text: "API", link: "/reference/api/" },
			{ text: "CLI", link: "/reference/cli" },
			{ text: "Live report", link: "https://blockoutgames.github.io/playthrough/report/", target: "_self" },
			{ text: "Changelog", link: `${repo}/blob/main/CHANGELOG.md` },
		],
		sidebar: [
			{
				text: "Guide",
				items: [
					{ text: "Install", link: "/guide/installation" },
					{ text: "Getting started", link: "/guide/getting-started" },
					{ text: "Test levels", link: "/guide/levels" },
					{ text: "Backstage", link: "/guide/backstage" },
					{ text: "Mocking", link: "/guide/mocking" },
					{ text: "Writing tests", link: "/guide/writing-tests" },
					{ text: "Generating tests", link: "/guide/generating-tests" },
					{ text: "Packages", link: "/guide/packages" },
				],
			},
			{
				text: "Recipes",
				items: [
					{ text: "A fast feedback loop", link: "/recipes/fast-loop" },
					{ text: "Lock down your remotes", link: "/recipes/exploits" },
					{ text: "Hunt down leaks", link: "/recipes/leaks" },
					{ text: "Test saves", link: "/recipes/saves" },
					{ text: "Generated inputs", link: "/recipes/properties" },
				],
			},
			{
				text: "Reference",
				items: [
					{ text: "API overview", link: "/reference/api/" },
					{ text: "Specs and tests", link: "/reference/api/spec" },
					{ text: "Sessions and players", link: "/reference/api/players" },
					{ text: "Locators", link: "/reference/api/locators" },
					{ text: "Assertions", link: "/reference/api/expect" },
					{ text: "Remotes and saves", link: "/reference/api/remotes" },
					{ text: "Command line", link: "/reference/cli" },
					{ text: "Configuration", link: "/reference/configuration" },
				],
			},
			{
				text: "Tools",
				items: [
					{ text: "Studio plugin", link: "/tools/plugin" },
					{ text: "VS Code extension", link: "/tools/vscode" },
					{ text: "AI agents", link: "/tools/ai" },
					{ text: "Coverage", link: "/tools/coverage" },
					{ text: "HTML report", link: "/tools/report" },
					{ text: "Continuous integration", link: "/tools/ci" },
					{ text: "Git hooks", link: "/tools/git" },
				],
			},
			{
				text: "Coming from",
				items: [
					{ text: "Jest-Lua", link: "/migrating/jest" },
					{ text: "TestEZ", link: "/migrating/testez" },
				],
			},
			{
				text: "More",
				items: [
					{ text: "Questions", link: "/faq" },
					{ text: "How it works", link: "/how-it-works" },
					{ text: "Troubleshooting", link: "/troubleshooting" },
					{ text: "Roadmap", link: "/roadmap" },
				],
			},
		],
	},
});
