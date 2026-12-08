import Foundation

enum MangaKakalotScraper {
    static func generateScript(baseUrl: String = "https://www.mangakakalove.com") -> String {
        """
        const BASE_URL = "\(baseUrl)";

        const Extension = {
            getFilters: function() {
                return [
                    {
                        type: 'select',
                        id: 'genre',
                        name: 'Genre',
                        values: [
                            "All", "Action", "Adaptation", "Adult", "Adventure", "Comedy", "Demons",
                            "Drama", "Ecchi", "Fantasy", "Gender Bender", "Harem", "Historical",
                            "Isekai", "Josei", "Magic", "Manga", "Manhua", "Manhwa", "Martial Arts",
                            "Mature", "Mecha", "Mystery", "Psychological", "Romance", "School Life",
                            "Sci-Fi", "Shoujo", "Shounen", "Slice of Life", "Supernatural", "Tragedy", "Webtoons"
                        ],
                        selectedIndex: 0
                    },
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
                        values: ["Latest", "Top View", "Newest"],
                        selectedIndex: 0
                    }
                ];
            },

            getPopularManga: async function(page) {
                const p = Math.max(1, page || 1);
                const url = `${BASE_URL}/manga-list/hot-manga?page=${p}`;
                const resp = await fetch(url, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();
                return this.parseMangaList(html);
            },

            getLatestUpdates: async function(page) {
                const p = Math.max(1, page || 1);
                const url = `${BASE_URL}/manga-list/latest-manga?page=${p}`;
                const resp = await fetch(url, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();
                return this.parseMangaList(html);
            },

            searchManga: async function(query, filters, page) {
                if (typeof filters === "number") {
                    page = filters;
                    filters = [];
                }
                const p = Math.max(1, page || 1);
                const trimmed = (query || "").trim();

                let genreParam = "all";
                let statusParam = "all";
                let sortParam = "latest";

                if (Array.isArray(filters)) {
                    for (const f of filters) {
                        if (f.id === "genre" && f.selectedIndex > 0 && f.values && f.values[f.selectedIndex]) {
                            genreParam = f.values[f.selectedIndex].toLowerCase().replace(/\\s+/g, "-");
                        } else if (f.id === "status" && f.selectedIndex > 0 && f.values && f.values[f.selectedIndex]) {
                            statusParam = f.values[f.selectedIndex].toLowerCase();
                        } else if (f.id === "sort" && f.selectedIndex > 0 && f.values && f.values[f.selectedIndex]) {
                            const sVal = f.values[f.selectedIndex];
                            if (sVal === "Top View") sortParam = "topview";
                            else if (sVal === "Newest") sortParam = "newest";
                            else sortParam = "latest";
                        }
                    }
                }

                if (trimmed.length > 0) {
                    const slug = encodeURIComponent(trimmed.toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, ""));
                    const resp = await fetch(`${BASE_URL}/search/story/${slug}?page=${p}`, {
                        headers: { "Referer": BASE_URL + "/" }
                    });
                    const html = await resp.text();
                    return this.parseSearchList(html);
                }

                const url = `${BASE_URL}/genre/${genreParam}?type=${sortParam}&state=${statusParam}&page=${p}`;
                const resp = await fetch(url, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();
                return this.parseMangaList(html);
            },

            parseSearchList: function(html) {
                const items = __yomi_selectAll(html, ".panel_story_list .story_item, .panel-search-story .itemupdate, .story_item");
                const mangas = [];
                const seen = new Set();
                for (const item of items) {
                    let link = __yomi_attr(item, "a[href*='/manga/']", "href") ||
                               __yomi_attr(item, "h3 a", "href") ||
                               __yomi_attr(item, "a", "href");
                    if (!link || link.includes("/chapter") || seen.has(link)) continue;
                    if (!link.startsWith("http")) {
                        link = `${BASE_URL}${link.startsWith('/') ? '' : '/'}${link}`;
                    }
                    seen.add(link);

                    let title = __yomi_text(item, "h3 a, .story_name a, h3, h4, .title") ||
                                __yomi_attr(item, "a[href*='/manga/']", "title") ||
                                __yomi_attr(item, "img", "alt") ||
                                __yomi_text(item, "");
                    title = (title || "").trim();
                    if (!title) continue;

                    let thumb = __yomi_attr(item, "img", "data-src") ||
                                __yomi_attr(item, "img", "data-lazy-src") ||
                                __yomi_attr(item, "img", "src");
                    if (thumb && !thumb.startsWith("http")) {
                        thumb = `${BASE_URL}${thumb.startsWith('/') ? '' : '/'}${thumb}`;
                    }

                    mangas.push({ url: link, title: title, thumbnailUrl: thumb });
                }
                return { mangas, hasNextPage: mangas.length >= 15 };
            },

            parseMangaList: function(html) {
                let items = __yomi_selectAll(html, ".list-comic-item-wrap, .list-truyen-item-wrap");
                if (!items || items.length === 0) {
                    items = __yomi_selectAll(html, ".itemupdate, .list-story-item, .content-genres-item, .story_item");
                }
                const mangas = [];
                const seen = new Set();
                for (const item of items) {
                    let link = __yomi_attr(item, "a[href*='/manga/']", "href") ||
                               __yomi_attr(item, "a.cover", "href") ||
                               __yomi_attr(item, "a.tooltip", "href") ||
                               __yomi_attr(item, "h3 a", "href") ||
                               __yomi_attr(item, "a", "href");
                    if (!link || link.includes("/chapter") || seen.has(link)) continue;
                    if (!link.startsWith("http")) {
                        link = `${BASE_URL}${link.startsWith('/') ? '' : '/'}${link}`;
                    }
                    seen.add(link);

                    let title = __yomi_text(item, "h3 a, a.item-title, .story_name a") ||
                                __yomi_attr(item, "a[href*='/manga/']", "title") ||
                                __yomi_text(item, "h3, h4, .title") ||
                                __yomi_attr(item, "img", "alt") ||
                                __yomi_attr(item, "", "title") ||
                                __yomi_text(item, "");
                    title = (title || "").trim();
                    if (!title) continue;

                    let thumb = __yomi_attr(item, "img", "data-src") ||
                                __yomi_attr(item, "img", "data-lazy-src") ||
                                __yomi_attr(item, "img", "src");
                    if (thumb && !thumb.startsWith("http")) {
                        thumb = `${BASE_URL}${thumb.startsWith('/') ? '' : '/'}${thumb}`;
                    }

                    mangas.push({ url: link, title: title, thumbnailUrl: thumb });
                }
                return { mangas, hasNextPage: mangas.length >= 15 };
            },

            parseMangaDetails: function(html) {
                const title = __yomi_text(html, ".manga-info-text h1, .story-info-right h1, .manga-info-top h1, h1") || "Manga";
                let desc = __yomi_text(html, "#contentBox, #panel-story-info-description, .panel-story-info-description, .description") || "";
                desc = desc.replace(/^[^:]{1,120}summary\\s*:\\s*/i, "").trim();

                let thumb = __yomi_attr(html, ".manga-info-pic img, .story-info-left img, .info-image img, .manga-info-top img", "data-src") ||
                            __yomi_attr(html, ".manga-info-pic img, .story-info-left img, .info-image img, .manga-info-top img", "src");
                if (thumb && !thumb.startsWith("http")) {
                    thumb = `${BASE_URL}${thumb.startsWith('/') ? '' : '/'}${thumb}`;
                }

                let author = "";
                let status = 1;
                const infoItems = __yomi_selectAll(html, "ul.manga-info-text li, .variations-tableInfo tr");
                for (const li of infoItems) {
                    const text = (__yomi_text(li, "") || "").trim();
                    const lower = text.toLowerCase();
                    if (lower.startsWith("author")) {
                        author = text.replace(/^author\\(s\\)\\s*:\\s*/i, "").replace(/^author\\s*:\\s*/i, "").trim();
                    } else if (lower.startsWith("status")) {
                        if (lower.includes("completed")) status = 2;
                        else if (lower.includes("ongoing")) status = 1;
                    }
                }

                const genreNodes = __yomi_selectAll(html, "ul.manga-info-text a[href*='/genre/'], .genres a");
                const genres = [];
                for (const g of genreNodes) {
                    const name = (__yomi_text(g, "") || "").trim();
                    if (name && !genres.includes(name)) genres.push(name);
                }

                return {
                    title: title.trim(),
                    author: author,
                    description: desc,
                    genres: genres,
                    thumbnailUrl: thumb || "",
                    status: status
                };
            },

            getMangaDetails: async function(url) {
                const fullUrl = this.canonicalize(url);
                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();
                return this.parseMangaDetails(html);
            },

            canonicalize: function(url) {
                let target = (url || "").trim();
                target = target.replace(/:\\/\\/(?:www\\.)?(?:mangakakalot\\.(?:com|gg|tv|org)|mangagoku\\.com|manganato\\.com|chapmanganato\\.to|natomanga\\.com|nelomanga\\.com)/gi, "://www.mangakakalove.com");
                if (target.includes("mangakakalove.com/chapter/")) {
                    target = target.replace("mangakakalove.com/chapter/", "mangakakalove.com/manga/");
                }
                if (!target.startsWith("http")) {
                    target = `${BASE_URL}${target.startsWith('/') ? '' : '/'}${target}`;
                }
                return target;
            },

            getChapterList: async function(url) {
                const fullUrl = this.canonicalize(url);

                let slug = "";
                const slugMatch = fullUrl.match(/\\/manga\\/([^\\/\\?#]+)/);
                if (slugMatch && slugMatch[1]) {
                    slug = slugMatch[1];
                }

                if (slug) {
                    try {
                        const apiUrl = `${BASE_URL}/api/manga/${slug}/chapters?limit=-1`;
                        const apiResp = await fetch(apiUrl, {
                            headers: {
                                "Referer": fullUrl,
                                "Accept": "application/json"
                            }
                        });
                        if (apiResp.ok) {
                            const apiData = await apiResp.json();
                            if (apiData && apiData.success && apiData.data && Array.isArray(apiData.data.chapters)) {
                                const chapters = [];
                                const list = apiData.data.chapters;
                                for (let i = 0; i < list.length; i++) {
                                    const ch = list[i];
                                    const chSlug = ch.chapter_slug || `chapter-${ch.chapter_num || (list.length - i)}`;
                                    const chUrl = `${BASE_URL}/manga/${slug}/${chSlug}`;
                                    const name = ch.chapter_name || `Chapter ${ch.chapter_num || (list.length - i)}`;
                                    let dateUpload = Date.now();
                                    if (ch.updated_at) {
                                        const parsed = Date.parse(ch.updated_at);
                                        if (!isNaN(parsed)) dateUpload = parsed;
                                    }
                                    chapters.push({
                                        url: chUrl,
                                        name: name.trim(),
                                        chapterNumber: typeof ch.chapter_num === "number" ? ch.chapter_num : (list.length - i),
                                        dateUpload: dateUpload
                                    });
                                }
                                if (chapters.length > 0) {
                                    return chapters;
                                }
                            }
                        }
                    } catch(e) {}
                }

                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();

                const links = __yomi_selectAll(html, ".row-content-chapter li a, .chapter-list a, .chapter-name, a[href*='/chapter']");
                const chapters = [];
                const seen = new Set();

                for (let idx = 0; idx < links.length; idx++) {
                    const link = links[idx];
                    let chUrl = __yomi_attr(link, "", "href");
                    if (!chUrl || seen.has(chUrl)) continue;
                    chUrl = this.canonicalize(chUrl);
                    if (seen.has(chUrl)) continue;
                    seen.add(chUrl);

                    const name = __yomi_text(link, "") || `Chapter ${links.length - idx}`;
                    const numMatch = chUrl.match(/chapter[-_](\\d+(?:\\.\\d+)?)/i) || name.match(/(?:chapter|ch\\.?)\\s*(\\d+(?:\\.\\d+)?)/i);
                    const chNum = numMatch ? parseFloat(numMatch[1]) : (links.length - idx);
                    chapters.push({
                        url: chUrl,
                        name: name.trim(),
                        chapterNumber: isNaN(chNum) ? (links.length - idx) : chNum,
                        dateUpload: Date.now()
                    });
                }
                return chapters;
            },

            getPageList: async function(url) {
                const fullUrl = this.canonicalize(url);
                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();

                let urls = [];
                const isValidPageImage = (u) => {
                    if (!u || !u.startsWith("http")) return false;
                    const lower = u.toLowerCase();
                    if (lower.includes("loadingimg") || lower.includes("404-avatar") || lower.includes("logo") || lower.includes("avatar")) return false;
                    if (lower.endsWith(".gif") || lower.endsWith(".svg")) return false;
                    return true;
                };

                // 1. Native SwiftSoup batch attribute extraction scoped to chapter reader
                if (typeof __yomi_attrAll === "function") {
                    const selector = ".container-chapter-reader img, img.img-loading, #readerarea img";
                    const dataSrcs = __yomi_attrAll(html, selector, "data-src");
                    const srcs = __yomi_attrAll(html, selector, "src");
                    const count = Math.max(dataSrcs.length, srcs.length);
                    for (let i = 0; i < count; i++) {
                        const u = (dataSrcs[i] && dataSrcs[i].length > 0) ? dataSrcs[i] : (srcs[i] || "");
                        if (isValidPageImage(u) && !urls.includes(u)) {
                            urls.push(u);
                        }
                    }
                }

                // 2. Fragment loop fallback
                if (urls.length === 0) {
                    const images = __yomi_selectAll(html, ".container-chapter-reader img, img.img-loading, #readerarea img");
                    for (const img of images) {
                        const pageUrl = __yomi_attr(img, "img", "data-src") ||
                                        __yomi_attr(img, "img", "src") ||
                                        __yomi_attr(img, "", "data-src") ||
                                        __yomi_attr(img, "", "src");
                        if (isValidPageImage(pageUrl) && !urls.includes(pageUrl)) {
                            urls.push(pageUrl);
                        }
                    }
                }

                // 3. Fallback regex extraction (excluding /thumb/ covers)
                if (urls.length === 0) {
                    const regex = /<img[^>]+(?:data-src|src)=["'](https?:\\/\\/[^"']+)["'][^>]*>/gi;
                    let m;
                    while ((m = regex.exec(html)) !== null) {
                        const link = m[1];
                        if (isValidPageImage(link) && !link.toLowerCase().includes("/thumb/") && !urls.includes(link)) {
                            urls.push(link);
                        }
                    }
                }

                return urls.map(pageUrl => ({
                    url: pageUrl,
                    headers: { "Referer": BASE_URL + "/" }
                }));
            }
        };
        """
    }
}
