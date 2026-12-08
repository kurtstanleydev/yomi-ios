import Foundation

enum MadaraScraper {
    static func generateScript(baseUrl: String) -> String {
        """
        const BASE_URL = "\(baseUrl)";

        const Extension = {
            getFilters: function() {
                return [
                    {
                        type: 'select',
                        id: 'status',
                        name: 'Status',
                        values: ["All", "Ongoing", "Completed"],
                        selectedIndex: 0
                    },
                    {
                        type: 'select',
                        id: 'sort',
                        name: 'Sort By',
                        values: ["Latest", "Most Views", "Newest"],
                        selectedIndex: 0
                    }
                ];
            },

            getPopularManga: async function(page) {
                const p = Math.max(1, page || 1);
                if (p <= 1) {
                    try {
                        const resp = await fetch(`${BASE_URL}/`);
                        if (resp.ok) {
                            const html = await resp.text();
                            const parsed = this.parseMangaList(html);
                            if (parsed.mangas && parsed.mangas.length >= 6) {
                                return parsed;
                            }
                        }
                    } catch(e) {}
                }

                const endpoints = [
                    `${BASE_URL}/browse?page=${p}`,
                    `${BASE_URL}/manga/?m_orderby=views&page=${p}`,
                    `${BASE_URL}/series/?page=${p}`,
                    `${BASE_URL}/comics?page=${p}`
                ];

                for (const ep of endpoints) {
                    try {
                        const resp = await fetch(ep);
                        if (!resp.ok) continue;
                        const html = await resp.text();
                        const parsed = this.parseMangaList(html);
                        if (parsed.mangas && parsed.mangas.length > 0) {
                            return parsed;
                        }
                    } catch(e) {}
                }

                return { mangas: [], hasNextPage: false };
            },

            getLatestUpdates: async function(page) {
                const p = Math.max(1, page || 1);
                const endpoints = [
                    `${BASE_URL}/browse?page=${p}`,
                    `${BASE_URL}/manga/?m_orderby=latest&page=${p}`,
                    `${BASE_URL}/latest?page=${p}`,
                    `${BASE_URL}/`
                ];

                for (const ep of endpoints) {
                    try {
                        const resp = await fetch(ep);
                        if (!resp.ok) continue;
                        const html = await resp.text();
                        const parsed = this.parseMangaList(html);
                        if (parsed.mangas && parsed.mangas.length > 0) {
                            return parsed;
                        }
                    } catch(e) {}
                }

                return this.getPopularManga(p);
            },

            searchManga: async function(query, filters, page) {
                if (typeof filters === "number") {
                    page = filters;
                    filters = [];
                }
                const p = Math.max(1, page || 1);
                const q = encodeURIComponent((query || "").trim());
                if (!q) return this.getPopularManga(p);

                const endpoints = [
                    `${BASE_URL}/browse?q=${q}&page=${p}`,
                    `${BASE_URL}/?s=${q}&post_type=wp-manga&page=${p}`,
                    `${BASE_URL}/search?q=${q}&page=${p}`
                ];

                for (const ep of endpoints) {
                    try {
                        const resp = await fetch(ep);
                        if (!resp.ok) continue;
                        const html = await resp.text();
                        const parsed = this.parseMangaList(html);
                        if (parsed.mangas && parsed.mangas.length > 0) {
                            return parsed;
                        }
                    } catch(e) {}
                }

                return { mangas: [], hasNextPage: false };
            },

            parseMangaList: function(html) {
                const selector = ".page-item-detail, .c-tabs-item__content, .manga-item, .post-title, a[href*='/comics/'], a[href*='/series/'], a[href*='/manga/']";
                const elements = __yomi_selectAll(html, selector);
                const mangas = [];
                const seen = new Set();

                for (const el of elements) {
                    let link = __yomi_attr(el, "a[href*='/comics/']", "href") ||
                               __yomi_attr(el, "a[href*='/series/']", "href") ||
                               __yomi_attr(el, "a[href*='/manga/']", "href") ||
                               __yomi_attr(el, "", "href");
                    if (!link) continue;

                    if (link.includes("/chapter") || link.endsWith("/comics") || link.endsWith("/series") || link.endsWith("/browse") || link.endsWith("/manga")) {
                        continue;
                    }
                    if (!link.startsWith("http")) {
                        link = `${BASE_URL}${link.startsWith('/') ? '' : '/'}${link}`;
                    }
                    if (seen.has(link)) continue;
                    seen.add(link);

                    let title = __yomi_text(el, ".post-title, .title, .series-title, h3, h4, h2") ||
                                __yomi_attr(el, "a", "title") ||
                                __yomi_attr(el, "img", "alt") ||
                                __yomi_text(el, "");
                    title = (title || "").trim();
                    if (!title || title.length > 120) continue;

                    let thumb = __yomi_attr(el, "img", "data-src") ||
                                __yomi_attr(el, "img", "data-lazy-src") ||
                                __yomi_attr(el, "img", "src");
                    if (thumb && !thumb.startsWith("http")) {
                        thumb = `${BASE_URL}${thumb.startsWith('/') ? '' : '/'}${thumb}`;
                    }

                    mangas.push({ url: link, title: title, thumbnailUrl: thumb || "" });
                }

                return { mangas, hasNextPage: mangas.length >= 10 };
            },

            getMangaDetails: async function(url) {
                const fullUrl = url.startsWith("http") ? url : `${BASE_URL}${url.startsWith('/') ? '' : '/'}${url}`;
                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();

                const title = __yomi_text(html, "h1, .post-title h1, .entry-title, .series-title") || "Manga";
                const desc = __yomi_text(html, ".description-summary, .manga-excerpt, .post-content, .synopsis, p.text--secondary") || "";
                let thumb = __yomi_attr(html, ".summary_image img, figure img, .thumb img, .series-cover img, img[alt*='poster']", "data-src") ||
                            __yomi_attr(html, ".summary_image img, figure img, .thumb img, .series-cover img, img[alt*='poster']", "src");
                if (thumb && !thumb.startsWith("http")) {
                    thumb = `${BASE_URL}${thumb.startsWith('/') ? '' : '/'}${thumb}`;
                }

                return {
                    title: title.trim(),
                    description: desc.trim(),
                    thumbnailUrl: thumb || "",
                    status: 1
                };
            },

            getChapterList: async function(url) {
                const fullUrl = url.startsWith("http") ? url : `${BASE_URL}${url.startsWith('/') ? '' : '/'}${url}`;
                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();

                const links = __yomi_selectAll(html, "a[href*='/chapter'], a[href*='/series/'], .wp-manga-chapter a, ul.main.version-chap li a, .chapter-item a");
                const chapters = [];
                const seen = new Set();

                for (let idx = 0; idx < links.length; idx++) {
                    const el = links[idx];
                    let chUrl = __yomi_attr(el, "", "href");
                    if (!chUrl) continue;

                    const isChapterLink = chUrl.includes("/chapter") ||
                                          chUrl.match(/\\/series\\/[^\\/]+\\/[a-zA-Z0-9_-]+$/) ||
                                          chUrl.includes("/ch-") || chUrl.includes("/chapters/");
                    if (!isChapterLink) continue;

                    if (!chUrl.startsWith("http")) {
                        chUrl = `${BASE_URL}${chUrl.startsWith('/') ? '' : '/'}${chUrl}`;
                    }
                    if (seen.has(chUrl)) continue;
                    seen.add(chUrl);

                    const name = (__yomi_text(el, "") || `Chapter ${links.length - idx}`).trim();
                    const numMatch = name.match(/(?:chapter|ch\\.?)\\s*(\\d+(?:\\.\\d+)?)/i) ||
                                     chUrl.match(/\\/chapter[\\/-](\\d+(?:\\.\\d+)?)/i);
                    const chNum = numMatch ? parseFloat(numMatch[1]) : (links.length - idx);

                    chapters.push({
                        url: chUrl,
                        name: name,
                        chapterNumber: isNaN(chNum) ? (links.length - idx) : chNum,
                        dateUpload: Date.now()
                    });
                }
                return chapters;
            },

            parsePageUrls: function(html) {
                const urls = [];
                const isPageImage = (u) => {
                    if (!u || !u.startsWith("http")) return false;
                    const lower = u.toLowerCase();
                    if (lower.includes("/covers/") || lower.includes("thumbnail") || lower.includes("cover.") ||
                        lower.includes("logo") || lower.includes("banner") || lower.includes("avatar")) {
                        return false;
                    }
                    if (lower.endsWith(".gif") || lower.endsWith(".svg")) return false;
                    return true;
                };

                // 1. Target reader DOM selectors
                const selector = ".page-break img, .reading-content img, #readerarea img, .chapter-image img, .reader-images img";
                const images = __yomi_selectAll(html, selector);
                for (const img of images) {
                    const pageUrl = __yomi_attr(img, "img", "data-src") ||
                                    __yomi_attr(img, "img", "data-lazy-src") ||
                                    __yomi_attr(img, "img", "data-original") ||
                                    __yomi_attr(img, "img", "src") ||
                                    __yomi_attr(img, "", "data-src") ||
                                    __yomi_attr(img, "", "src");
                    if (isPageImage(pageUrl) && !urls.includes(pageUrl)) {
                        urls.push(pageUrl);
                    }
                }

                // 2. Direct CDN / SSR JSON extraction (unescapes HTML &quot; and JSON \\/ for Astro/Next sites like Asura & Flame)
                if (urls.length === 0) {
                    const normalized = html.replace(/&quot;/g, '"').replace(/\\\\\\//g, '/');
                    const regex = /https?:\\/\\/[^\\s"'<>\\\\]+(?:asura-images\\/chapters|uploads\\/images\\/series|uploads\\/images|chapters|reader|storage)[^\\s"'<>\\\\]+\\.(?:webp|jpg|jpeg|png)(?:\\?[^\\s"'<>\\\\]*)?/gi;
                    let m;
                    while ((m = regex.exec(normalized)) !== null) {
                        const link = m[0];
                        if (isPageImage(link) && !urls.includes(link)) {
                            urls.push(link);
                        }
                    }
                }

                return urls;
            },

            getPageList: async function(url) {
                const fullUrl = url.startsWith("http") ? url : `${BASE_URL}${url.startsWith('/') ? '' : '/'}${url}`;
                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();
                const urls = this.parsePageUrls(html);

                return urls.map(pageUrl => ({
                    url: pageUrl,
                    headers: { "Referer": BASE_URL + "/" }
                }));
            }
        };
        """
    }
}
