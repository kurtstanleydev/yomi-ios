import Foundation

enum MangaKatanaScraper {
    static func generateScript(baseUrl: String = "https://mangakatana.com") -> String {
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
                        values: ["Manga Directory", "Latest Update", "New Manga"],
                        selectedIndex: 0
                    }
                ];
            },

            getPopularManga: async function(page) {
                const p = Math.max(1, page || 1);
                const url = (p <= 1) ? `${BASE_URL}/manga` : `${BASE_URL}/manga/page/${p}`;
                const resp = await fetch(url, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();
                return this.parseMangaList(html);
            },

            getLatestUpdates: async function(page) {
                const p = Math.max(1, page || 1);
                const url = (p <= 1) ? `${BASE_URL}/latest` : `${BASE_URL}/latest/page/${p}`;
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

                if (trimmed.length > 0) {
                    if (p > 1) {
                        return { mangas: [], hasNextPage: false };
                    }
                    const bodyData = `s=${encodeURIComponent(trimmed)}&search_by=m_name`;
                    const resp = await fetch(`${BASE_URL}/`, {
                        method: "POST",
                        headers: {
                            "Content-Type": "application/x-www-form-urlencoded",
                            "X-Requested-With": "XMLHttpRequest",
                            "Referer": BASE_URL + "/"
                        },
                        body: bodyData
                    });
                    const html = await resp.text();
                    return this.parseSearchResults(html);
                }

                // Respect Sort filter when browsing without a query
                if (Array.isArray(filters)) {
                    for (const f of filters) {
                        if (f.id === "sort" && f.selectedIndex > 0 && f.values && f.values[f.selectedIndex]) {
                            const val = f.values[f.selectedIndex];
                            if (val === "Latest Update") {
                                return this.getLatestUpdates(p);
                            } else if (val === "New Manga") {
                                const url = (p <= 1) ? `${BASE_URL}/new-manga` : `${BASE_URL}/new-manga/page/${p}`;
                                const resp = await fetch(url, { headers: { "Referer": BASE_URL + "/" } });
                                const html = await resp.text();
                                return this.parseMangaList(html);
                            }
                        }
                    }
                }

                return this.getPopularManga(p);
            },

            parseSearchResults: function(html) {
                const items = __yomi_selectAll(html, ".item");
                const mangas = [];
                const seen = new Set();

                for (const item of items) {
                    let link = __yomi_attr(item, ".text a.title, .d-cell.text a.title, a.title", "href") ||
                               __yomi_attr(item, "a[href*='/manga/']", "href");
                    if (!link || link.includes("/chapter") || link.match(/\\/c\\d+/) || seen.has(link)) continue;
                    if (!link.startsWith("http")) {
                        link = `${BASE_URL}${link.startsWith('/') ? '' : '/'}${link}`;
                    }
                    seen.add(link);

                    let title = __yomi_text(item, ".d-cell.text a.title, .text a.title, .text a, h3.title a") ||
                                __yomi_text(item, "a.title") ||
                                __yomi_attr(item, "a.title", "title") || "";
                    title = title.replace(/\\[Cover\\]/gi, "").trim();
                    if (!title) continue;

                    let thumb = __yomi_attr(item, "img", "data-src") ||
                                __yomi_attr(item, "img", "src");
                    if (thumb && !thumb.startsWith("http")) {
                        thumb = `${BASE_URL}${thumb.startsWith('/') ? '' : '/'}${thumb}`;
                    }

                    mangas.push({ url: link, title: title, thumbnailUrl: thumb || "" });
                }

                return { mangas: mangas, hasNextPage: false };
            },

            parseMangaList: function(html) {
                let items = __yomi_selectAll(html, "#book_list .item");
                if (!items || items.length === 0) {
                    items = __yomi_selectAll(html, ".uk-grid .item, .item");
                }
                const mangas = [];
                const seen = new Set();

                for (const item of items) {
                    let link = __yomi_attr(item, "h3.title a", "href") ||
                               __yomi_attr(item, "a[href*='/manga/']", "href") ||
                               __yomi_attr(item, "a", "href");
                    if (!link || link.includes("/chapter") || link.match(/\\/c\\d+/) || link.endsWith("/manga") || seen.has(link)) continue;
                    if (!link.startsWith("http")) {
                        link = `${BASE_URL}${link.startsWith('/') ? '' : '/'}${link}`;
                    }
                    seen.add(link);

                    let title = __yomi_text(item, "h3.title a") ||
                                __yomi_attr(item, "h3.title a", "title") ||
                                __yomi_text(item, ".title a") ||
                                __yomi_attr(item, "img", "alt") || "";
                    title = title.replace(/\\[Cover\\]/gi, "").trim();
                    if (!title) continue;

                    // Prefer concrete <img> src/data-src over <picture><source srcset> (avoids AVIF/multi-descriptor strings)
                    let thumb = __yomi_attr(item, "img", "data-src") ||
                                __yomi_attr(item, "img", "src") ||
                                (__yomi_attr(item, "picture source[type='image/webp']", "srcset") || "").split(/\\s+/)[0];
                    if (thumb && !thumb.startsWith("http")) {
                        thumb = `${BASE_URL}${thumb.startsWith('/') ? '' : '/'}${thumb}`;
                    }

                    mangas.push({ url: link, title: title, thumbnailUrl: thumb || "" });
                }

                return { mangas: mangas, hasNextPage: mangas.length >= 20 };
            },

            parseMangaDetails: function(html) {
                const title = __yomi_text(html, "h1.heading, h1") || "Manga";
                let desc = __yomi_text(html, ".summary p") || __yomi_text(html, ".summary, .description, p.description") || "";
                desc = desc.replace(/^Description\\s*/i, "").trim();

                const author = (__yomi_text(html, "a.author, .author") || "").trim();
                const genreEls = __yomi_selectAll(html, ".genres a");
                const genres = [];
                for (const el of genreEls) {
                    const g = (__yomi_text(el, "") || "").trim();
                    if (g && !genres.includes(g)) genres.push(g);
                }

                let thumb = __yomi_attr(html, ".cover img, .media .wrap_img img", "data-src") ||
                            __yomi_attr(html, ".cover img, .media .wrap_img img", "src");
                if (thumb && !thumb.startsWith("http")) {
                    thumb = `${BASE_URL}${thumb.startsWith('/') ? '' : '/'}${thumb}`;
                }

                let status = 1;
                const statusText = (__yomi_text(html, ".value.status, .status, .meta") || "").toLowerCase();
                if (statusText.includes("completed")) {
                    status = 2;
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
                const fullUrl = url.startsWith("http") ? url : `${BASE_URL}${url.startsWith('/') ? '' : '/'}${url}`;
                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();
                return this.parseMangaDetails(html);
            },

            parseChapterList: function(html, mangaUrl) {
                // Scope strictly to the manga's own chapter table first so sidebar/related manga
                // chapters (e.g. Boruto on Naruto's page) never pollute the chapter list.
                let links = __yomi_selectAll(html, ".chapters .chapter a");
                if (!links || links.length === 0) {
                    links = __yomi_selectAll(html, ".uk-table tr .chapter a, tr .chapter a");
                }

                let mangaSlug = "";
                const slugMatch = (mangaUrl || "").match(/\\/manga\\/([^\\/\\?#]+)/);
                if (slugMatch && slugMatch[1]) {
                    mangaSlug = `/manga/${slugMatch[1]}/`;
                }

                const chapters = [];
                const seen = new Set();

                for (let idx = 0; idx < links.length; idx++) {
                    const el = links[idx];
                    let chUrl = __yomi_attr(el, "", "href");
                    if (!chUrl) continue;
                    if (!chUrl.startsWith("http")) {
                        chUrl = `${BASE_URL}${chUrl.startsWith('/') ? '' : '/'}${chUrl}`;
                    }
                    if (!chUrl.match(/\\/c\\d+/)) continue;
                    if (mangaSlug && !chUrl.includes(mangaSlug)) continue;
                    if (seen.has(chUrl)) continue;
                    seen.add(chUrl);

                    const name = __yomi_text(el, "") || `Chapter ${links.length - idx}`;
                    const numMatch = chUrl.match(/\\/c(\\d+(?:\\.\\d+)?)/) || name.match(/(?:chapter|ch\\.?)\\s*(\\d+(?:\\.\\d+)?)/i);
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

            getChapterList: async function(url) {
                const fullUrl = url.startsWith("http") ? url : `${BASE_URL}${url.startsWith('/') ? '' : '/'}${url}`;
                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();
                return this.parseChapterList(html, fullUrl);
            },

            getPageList: async function(url) {
                const fullUrl = url.startsWith("http") ? url : `${BASE_URL}${url.startsWith('/') ? '' : '/'}${url}`;
                const resp = await fetch(fullUrl, { headers: { "Referer": BASE_URL + "/" } });
                const html = await resp.text();

                // 1. Primary: Extract thzq JS image array
                const thzqMatch = html.match(/var\\s+thzq\\s*=\\s*\\[(.*?)\\];/s);
                if (thzqMatch && thzqMatch[1]) {
                    const raw = thzqMatch[1];
                    const urls = raw.match(/https?:\\/\\/[^\\s"'<>,\\\\]+/g);
                    if (urls && urls.length > 0) {
                        return urls.map(u => ({
                            url: u.replace(/\\\\/g, ''),
                            headers: { "Referer": "https://mangakatana.com/" }
                        }));
                    }
                }

                // 2. Secondary fallback: Extract ytaw or any JS array with token image URLs
                const arrayMatch = html.match(/var\\s+(?:ytaw|[a-zA-Z0-9_]+)\\s*=\\s*\\[(.*?)\\];/s);
                if (arrayMatch && arrayMatch[1]) {
                    const raw = arrayMatch[1];
                    const urls = raw.match(/https?:\\/\\/[^\\s"'<>,\\\\]+/g);
                    if (urls && urls.length > 0) {
                        return urls.map(u => ({
                            url: u.replace(/\\\\/g, ''),
                            headers: { "Referer": "https://mangakatana.com/" }
                        }));
                    }
                }

                // 3. Fallback: Direct regex extraction of token URLs in HTML
                const tokenMatches = html.match(/https?:\\/\\/i\\d*\\.mangakatana\\.com\\/token\\/[^\\s"'<>,\\\\]+/g);
                if (tokenMatches && tokenMatches.length > 0) {
                    const unique = Array.from(new Set(tokenMatches));
                    return unique.map(u => ({
                        url: u.replace(/\\\\/g, ''),
                        headers: { "Referer": "https://mangakatana.com/" }
                    }));
                }

                return [];
            }
        };
        """
    }
}
