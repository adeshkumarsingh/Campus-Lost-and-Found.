(() => {
  const page = location.pathname.split("/").pop();
  const isLost = page === "report-lost.html" || page === "lost-listings.html";
  const workspace = page === "dashboard.html" || page === "staff.html";
  const clientConfig = window.campusSupabase;
  const main = document.querySelector("main");
  const status = document.createElement("p");
  status.className = "notice";
  status.setAttribute("role", "status");
  const bucket = "campus-report-photos";
  const labels = {
    open: "Open", awaiting_deposit: "Awaiting deposit", in_custody: "In custody",
    under_review: "Under review", ready_for_pickup: "Ready for pickup", returned: "Returned",
    rejected: "Rejected", closed: "Closed",
  };
  const isDocument = (category) => ["Documents", "ID cards"].includes(category);

  function node(tag, value) {
    const result = document.createElement(tag);
    if (value) result.textContent = value;
    return result;
  }

  function notice(text) {
    if (!status.isConnected) main.prepend(status);
    status.textContent = text;
  }

  function signInNotice() {
    notice("Sign in to view listings and submit reports for your university. ");
    const link = node("a", "Student Sign In");
    link.href = "login.html";
    const staff = node("a", "Official Sign In");
    staff.href = "admin-login.html";
    status.append(link, document.createTextNode(" · "), staff);
  }

  function fail(error) {
    if (["PGRST202", "PGRST205"].includes(error?.code)) {
      notice("University listings are awaiting the database migration. Contact the CampusFind administrator.");
    } else {
      notice(error?.message || "This action could not be completed.");
    }
  }

  function details(target, title, text) {
    const card = node("article");
    card.className = "panel record";
    card.append(node("h3", title));
    if (text) card.append(node("p", text));
    target.append(card);
    return card;
  }

  if (!window.supabase || !clientConfig) {
    if (!workspace) notice("University sign-in could not load. Check your connection and refresh.");
    return;
  }

  const client = window.campusClient ??= window.supabase.createClient(clientConfig.url, clientConfig.publishableKey);
  async function rpc(name, args) {
    const result = await client.rpc(name, args);
    if (result.error) throw result.error;
    return result.data;
  }

  function connect(form, submit, onError = fail) {
    const button = form.querySelector("[type=submit]");
    button.disabled = false;
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      const formData = Object.fromEntries(new FormData(form));
      button.disabled = true;
      try { await submit(formData); } catch (error) { onError(error); }
      finally { button.disabled = false; }
    });
    return button;
  }

  function documentPhotoConfirmation(form) {
    const category = form.querySelector("#item-category");
    const photo = form.querySelector("#photo");
    const panel = form.querySelector("#document-privacy");
    const box = form.querySelector("#photo-redacted");
    const reset = () => {
      const required = isDocument(category.value) && (isLost || photo.files.length > 0);
      panel.hidden = !required;
      box.disabled = !required;
      box.required = required;
      box.checked = false;
    };
    category.addEventListener("change", reset);
    photo.addEventListener("change", reset);
    reset();
  }

  function campusToday() {
    const parts = new Intl.DateTimeFormat("en-GB", {
      timeZone: "Asia/Kolkata", year: "numeric", month: "2-digit", day: "2-digit",
    }).formatToParts(new Date());
    const value = (type) => parts.find((part) => part.type === type).value;
    return [value("year"), value("month"), value("day")].join("-");
  }

  function report(account, user) {
    const form = main.querySelector("form");
    if (account.account_role !== "student" && (isLost || account.account_role !== "security_official")) {
      notice("Only students can file lost reports. Students and Security Officers can file found reports for this university.");
      return;
    }
    const staffReport = account.account_role === "security_official";
    if (staffReport) {
      form.querySelector("#staff-finder-field").hidden = false;
      const finder = form.querySelector("#staff-finder-registration");
      finder.disabled = false;
      finder.required = true;
    }
    documentPhotoConfirmation(form);
    const dateInput = form.querySelector("#item-date");
    dateInput.max = campusToday();
    dateInput.addEventListener("focus", () => { dateInput.max = campusToday(); });
    form.closest(".panel").querySelector(".notice").textContent =
      "This report will be filed under " + account.campus_name + ". Ownership details are kept separate from listings.";
    connect(form, async (data) => {
      const today = campusToday();
      dateInput.max = today;
      if (!data["item-date"] || data["item-date"] > today) throw new Error("Select today or an earlier date.");
      const file = data.photo?.size ? data.photo : null;
      if (isLost && !file) throw new Error("Attach a photo before submitting a lost report.");
      if (file && (!["image/jpeg", "image/png", "image/webp"].includes(file.type) || file.size > 500 * 1024)) {
        throw new Error("Choose a JPEG, PNG or WebP image up to 500 KB.");
      }
      if (file && isDocument(data.category) && data.photo_redacted !== "yes") {
        throw new Error("Confirm that the private document details are covered.");
      }
      const digest = async (bytes) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)), b => b.toString(16).padStart(2, "0")).join("");
      const signature = await digest(new TextEncoder().encode(JSON.stringify({
        ...data, photo: file ? await digest(await file.arrayBuffer()) : null,
      })));
      const retryKey = ["campusfind-pending", user.id, account.campus, page, signature].join(":");
      const pending = sessionStorage.getItem(retryKey);
      const id = pending || crypto.randomUUID();
      sessionStorage.setItem(retryKey, id);
      const alreadySaved = pending && (await reportNumbers([{ id }])).has(id);
      let uploaded = null;
      if (file && !alreadySaved) {
        const path = account.campus + "/" + user.id + "/" + id;
        const { error } = await client.storage.from(bucket).upload(path, file, { contentType: file.type });
        if (error && !(pending && (error.statusCode == 409 || error.error === "Duplicate" || /already exists/i.test(error.message)))) throw error;
        uploaded = path;
      }
      try {
        const payload = {
          report_id: id, report_title: data["item-name"],
          report_category: data.category, report_location: data.location, report_date: data["item-date"],
          report_description: data.description, ownership_detail: data["ownership-detail"],
          item_color: data.color, item_time: data["item-time"] || null,
          uploaded_photo: uploaded, redacted: data.photo_redacted === "yes",
        };
        if (!alreadySaved && staffReport) {
          await rpc("campus_staff_file_found", { ...payload, finder_registration: data["finder-registration"] });
        } else if (!alreadySaved) {
          await rpc("campus_create_report", { ...payload, report_kind: isLost ? "lost" : "found" });
        }
      } catch (error) {
        if (error.code !== "23505" || !(await reportNumbers([{ id }])).has(id)) {
          if (uploaded && error.code) await client.storage.from(bucket).remove([uploaded]);
          throw error;
        }
      }
      sessionStorage.removeItem(retryKey);
      if (account.account_role === "student") {
        const nextStep = isLost ? null : "Drop the item off promptly, or arrange collection from Found Reports below.";
        openDashboardAfterSave("report", id, nextStep);
        return;
      }
      form.reset();
      form.querySelector("#item-category").dispatchEvent(new Event("change"));
      const number = (await reportNumbers([{ id }]).catch(() => new Map())).get(id);
      notice("Report submitted to " + account.campus_name + (number ? ". Report ID: " + number : "."));
      const link = node("a", "Open Security Office");
      link.href = "staff.html";
      status.append(document.createTextNode(" "), link);
      status.scrollIntoView({ block: "nearest" });
    });
  }

  function lookupMyReports() {
    return rpc("campus_my_reports").catch(() => []);
  }

  async function reportNumbers(rows) {
    if (!rows.length) return new Map();
    try {
      const numbers = await rpc("campus_report_numbers", { report_ids: rows.map((row) => row.id) });
      return new Map(numbers.map((row) => [row.id, String(row.report_number)]));
    } catch (error) {
      if (error.code !== "PGRST202") throw error;
      return new Map();
    }
  }

  async function listings(account) {
    const resultHeading = document.querySelector("#results");
    const target = document.querySelector("#lost-listings") || node("div");
    if (resultHeading) {
      target.className = "record-grid";
      resultHeading.parentElement.querySelector(".notice")?.remove();
      resultHeading.after(target);
    }

    const myFoundReports = !isLost && account.account_role === "student"
      ? new Set((await lookupMyReports()).filter((item) => item.kind === "found").map((item) => item.id))
      : new Set();
    const pageSize = 24;
    let pageNumber = 1;
    let requestNumber = 0;
    let filters = {};
    let legacyReports;
    const pager = node("nav", null, "listing-pagination");
    pager.setAttribute("aria-label", "Listing pages");
    const previous = node("button", "Previous", "button secondary");
    const next = node("button", "Next", "button secondary");
    const pageLabel = node("span");
    pageLabel.setAttribute("aria-live", "polite");
    previous.type = next.type = "button";
    pager.append(previous, pageLabel, next);
    pager.hidden = true;
    target.after(pager);

    const addListingPhoto = async (card, item) => {
      if (!item.photo_path) return;
      const { data } = await client.storage.from(bucket).download(item.photo_path);
      if (!data || !card.isConnected) return;
      const photo = node("img");
      const url = URL.createObjectURL(data);
      photo.className = "listing-photo";
      photo.alt = item.title;
      photo.addEventListener("load", () => URL.revokeObjectURL(url), { once: true });
      photo.addEventListener("error", () => { URL.revokeObjectURL(url); photo.remove(); }, { once: true });
      photo.src = url;
      card.prepend(photo);
    };

    const render = (matches, numbers) => {
      target.replaceChildren();
      if (!matches.length) target.append(node("p", "No matching items for your university."));
      for (const item of matches) {
        const card = node("article");
        card.className = isLost ? "panel listing" : "panel record";
        const caption = node("div");
        caption.className = "listing-caption";
        const number = numbers.get(item.id);
        caption.append(node("h3", item.title));
        if (number) {
          const reference = node("p", isLost ? "Lost Report ID" : "Found Report ID");
          reference.className = "hint";
          reference.append(node("code", number));
          caption.append(reference);
        }
        card.append(caption);
        target.append(card);
        addListingPhoto(card, item).catch(() => {});
        if (!isLost) {
          card.append(node("p", item.category + " · " + item.location + " · " + item.incident_date));
          card.append(node("p", item.description));
          if (myFoundReports.has(item.id)) {
            card.append(node("p", "You reported this item as found. Another student can claim it.", "hint"));
          } else if (account.account_role === "student") {
            const link = node("a", "Claim this item");
            link.className = "button secondary";
            link.href = "claim.html?item=" + encodeURIComponent(number || item.id);
            card.append(link);
          }
        }
      }
    };
    async function fetchRows(offset) {
      const keyword = (filters.keyword || "").trim();
      const category = filters.category || "";
      const place = (filters["search-location"] || "").trim();
      const date = filters["found-date"] || null;
      if (!legacyReports) {
        try {
          return await rpc("campus_search_reports", {
            requested_kind: isLost ? "lost" : "found", keyword, category_filter: category,
            location_filter: place, from_date: date, requested_offset: offset, requested_limit: pageSize + 1,
          });
        } catch (error) {
          if (error.code !== "PGRST202") throw error;
          legacyReports = await rpc("campus_list_reports", { requested_kind: isLost ? "lost" : "found" });
          notice("University: " + account.campus_name + ". Search uses the latest records until the search migration is installed.");
        }
      }
      return legacyReports.filter((row) =>
        (!keyword || [row.title, row.description].join(" ").toLowerCase().includes(keyword.toLowerCase())) &&
        (!category || row.category === category) &&
        (!place || (row.location || "").toLowerCase().includes(place.toLowerCase())) &&
        (!date || row.incident_date >= date)
      ).slice(offset, offset + pageSize + 1);
    }

    async function load(requestedPage) {
      const ticket = ++requestNumber;
      const previousDisabled = previous.disabled;
      const nextDisabled = next.disabled;
      previous.disabled = next.disabled = true;
      try {
        const rows = await fetchRows((requestedPage - 1) * pageSize);
        const visibleRows = rows.slice(0, pageSize);
        const numbers = await reportNumbers(visibleRows);
        if (ticket !== requestNumber) return;
        pageNumber = requestedPage;
        render(visibleRows, numbers);
        previous.disabled = pageNumber <= 1;
        next.disabled = rows.length <= pageSize;
        pager.hidden = previous.disabled && next.disabled;
        pageLabel.textContent = "Page " + pageNumber;
      } catch (error) {
        if (ticket !== requestNumber) return;
        previous.disabled = previousDisabled;
        next.disabled = nextDisabled;
        fail(error);
      }
    }

    previous.addEventListener("click", () => load(pageNumber - 1));
    next.addEventListener("click", () => load(pageNumber + 1));
    if (resultHeading) connect(main.querySelector("form"), async (values) => { filters = values; await load(1); });
    await load(1);
  }

  function openDashboardAfterSave(type, id, nextStep = null) {
    sessionStorage.setItem("campusfind-dashboard-saved", JSON.stringify({ type, id, nextStep }));
    location.assign("dashboard.html");
  }

  function claim(account) {
    if (account.account_role !== "student") { notice("Use a student account to submit a claim."); return; }
    const form = main.querySelector("form");
    const feedback = form.querySelector("#claim-feedback");
    const itemField = form.elements["item-reference"];
    const selfClaimMessage = "You reported this item as found. Only another student from your university can claim it.";
    const showFeedback = (message) => {
      feedback.hidden = false;
      feedback.textContent = message;
    };

    form.closest(".panel").querySelector(".notice").textContent = "You can claim items in Security Office custody at your university. Open an item from Search Items to fill its report ID automatically.";
    const item = new URLSearchParams(location.search).get("item");
    if (item) {
      itemField.value = item;
      itemField.readOnly = true;
    }

    const myReports = lookupMyReports();
    const isOwnFoundReport = (rows, id) => rows.some((row) => row.kind === "found" && row.id.toLowerCase() === id.toLowerCase());
    const submit = connect(form, async (data) => {
      const enteredId = data["item-reference"].trim();
      const proof = data["ownership-proof"].trim();
      const isNumber = /^\d{6}$/.test(enteredId);
      if (!isNumber && !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(enteredId)) {
        throw new Error("Enter the six-digit Found Report ID shown in Search Items.");
      }
      if (!proof) throw new Error("Describe what shows that the item belongs to you.");
      showFeedback("Submitting your claim…");
      const id = isNumber ? await rpc("campus_found_report_by_number", { found_number: Number(enteredId) }) : enteredId;
      if (!id) throw new Error("Item is unavailable for this account");
      if (isOwnFoundReport(await myReports, id)) throw new Error(selfClaimMessage);
      const payload = { item_id: id, proof };
      const reference = data["linked-loss"]
        ? await rpc("campus_claim_item_with_report", { ...payload, lost_id: data["linked-loss"] })
        : await rpc("campus_claim_item", payload);
      openDashboardAfterSave("claim", reference);
    }, (error) => {
      if (error?.message === "Item is unavailable for this account") {
        showFeedback("This report is unavailable to claim. Check that the item is in Security Office custody at your university and was reported by another account.");
      } else if (error?.code === "23505") {
        showFeedback("You already have an active claim for this item.");
      } else if (error?.code === "PGRST202") {
        showFeedback("Claim submission is unavailable until the required database migration is applied.");
      } else {
        showFeedback(error?.message || "Your claim could not be saved. Please try again.");
      }
      feedback.focus();
    });

    myReports.then(async (rows) => {
      if (item && isOwnFoundReport(rows, item.trim())) {
        submit.disabled = true;
        showFeedback(selfClaimMessage);
      }
      const open = rows.filter((row) => row.kind === "lost" && row.status === "open");
      if (!open.length) return;
      const numbers = await reportNumbers(open).catch(() => new Map());
      const select = form.elements["linked-loss"];
      for (const row of open) {
        const number = numbers.get(row.id);
        const option = node("option", number ? row.title + " · " + number : row.title);
        option.value = row.id;
        select.append(option);
      }
      select.disabled = false;
      form.querySelector("#linked-loss-field").hidden = false;
    });
  }

  function reportStatus(row) {
    return row.kind === "lost" && row.status === "returned" ? "Recovered" : (labels[row.status] || row.status);
  }

  function addNextStep(card, message, linkLabel, href) {
    const next = node("p", null, "next-step");
    next.append(node("strong", "Next step: "), document.createTextNode(message));
    if (href) {
      const link = node("a", linkLabel);
      link.href = href;
      next.append(document.createTextNode(" "), link);
    }
    card.append(next);
    return next;
  }

  function addFoundHandoff(card, handoff) {
    const notice = addNextStep(card, handoff.contact_requested
      ? "Callback requested. Keep your registered mobile available for Security Staff."
      : "Drop off the item promptly, or ask Security Staff to call you.");
    notice.setAttribute("role", "status");
    const actions = node("div");
    actions.className = "actions";
    const callback = node("button", handoff.contact_requested ? "Callback requested" : "Request a Call");
    callback.type = "button";
    callback.className = "button secondary";
    callback.disabled = handoff.contact_requested;
    callback.addEventListener("click", async () => {
      callback.disabled = true;
      try {
        await rpc("campus_request_finder_contact", { item_id: handoff.id });
        callback.textContent = "Callback requested";
        notice.textContent = "Next step: Callback requested. Keep your registered mobile available for Security Staff.";
      } catch (error) {
        callback.disabled = false;
        notice.textContent = error?.message || "Unable to request a call.";
      }
    });
    actions.append(callback);
    card.append(actions);
  }

  async function studentDashboard(account) {
    const message = document.querySelector("#dashboard-data-notice");
    message.textContent = account.campus_name;
    let saved = null;
    try {
      saved = JSON.parse(sessionStorage.getItem("campusfind-dashboard-saved") || "null");
    } catch {
      saved = null;
    }
    sessionStorage.removeItem("campusfind-dashboard-saved");
    if (saved?.id && ["report", "claim"].includes(saved.type)) {
      const number = saved.type === "report" ? (await reportNumbers([saved]).catch(() => new Map())).get(saved.id) : saved.id;
      const receipt = node("p", (saved.type === "report" ? "Report" : "Claim") + " saved." + (number ? " Reference: " + number : "") + (saved.nextStep ? ". " + saved.nextStep : ""));
      receipt.className = "notice";
      receipt.setAttribute("role", "status");
      message.after(receipt);
    }
    const reportLists = [
      ["lost", document.querySelector("#student-lost-reports"), "No lost reports yet."],
      ["found", document.querySelector("#student-found-reports"), "No found reports yet."],
    ];
    const claimList = document.querySelector("#student-claims");
    for (const [, list] of reportLists) list.replaceChildren(node("p", "Loading…"));
    claimList.replaceChildren(node("p", "Loading…"));

    function renderRows(list, rows, empty) {
      list.replaceChildren();
      for (const row of rows) {
        const reference = row.kind ? numbers.get(row.id) : row.id;
        const card = details(list, row.title, reportStatus(row) + (reference ? " · " + reference : ""));
        if (row.kind === "found" && row.status === "awaiting_deposit") {
          const handoff = handoffs.get(row.id);
          if (handoff) addFoundHandoff(card, handoff);
          else addNextStep(card, "Drop the item at the Security Office as soon as possible.");
        } else if (row.kind === "lost" && row.status === "open") {
          addNextStep(card, "Look for a matching found item and link this report when you claim it.", "Search found items", "search.html");
          const recover = node("button", "I found it");
          recover.type = "button";
          recover.className = "button secondary";
          recover.addEventListener("click", async () => {
            if (!confirm("Mark this lost report as Recovered and remove it from active listings?")) return;
            recover.disabled = true;
            try {
              await rpc("campus_resolve_my_lost_report", { item_id: row.id });
              location.reload();
            } catch (error) {
              fail(error);
              recover.disabled = false;
            }
          });
          card.append(recover);
        } else if (row.kind === "found" && row.status === "in_custody") {
          addNextStep(card, "Security has the item. Watch for a return update in your dashboard.");
        } else if (row.status === "under_review") {
          addNextStep(card, "Keep your ownership proof ready and check your dashboard for the decision.");
        } else if (row.status === "ready_for_pickup") {
          addNextStep(card, "Bring your ownership proof to the Security Office to collect the item.");
        } else if (row.status === "rejected") {
          addNextStep(card, "If the item is still missing, review the found listings for another match.", "Search found items", "search.html");
        }
      }
      if (!rows.length) list.append(node("p", empty));
    }

    const [reportResult, claimResult, handoffResult] = await Promise.allSettled([
      rpc("campus_my_reports"), rpc("campus_my_claims"), rpc("campus_my_found_handoffs"),
    ]);
    const handoffs = new Map(handoffResult.status === "fulfilled" ? handoffResult.value.map((row) => [row.id, row]) : []);
    const numbers = await reportNumbers(reportResult.value || []).catch(() => new Map());
    for (const [kind, list, empty] of reportLists) {
      if (reportResult.status === "fulfilled") renderRows(list, reportResult.value.filter((row) => row.kind === kind), empty);
      else list.replaceChildren(node("p", reportResult.reason?.message || "Could not load reports."));
    }
    if (claimResult.status === "fulfilled") renderRows(claimList, claimResult.value, "No claims yet.");
    else claimList.replaceChildren(node("p", claimResult.reason?.message || "Could not load claims."));
  }

  function staffAction(label, task) {
    const button = node("button", label);
    button.type = "button";
    button.className = "button secondary";
    button.addEventListener("click", async () => {
      button.disabled = true;
      try { await task(); location.reload(); }
      catch (error) { fail(error); button.disabled = false; }
    });
    return button;
  }

  async function pendingDeposits() {
    try {
      return await rpc("campus_staff_deposit_queue");
    } catch (error) {
      if (error.code !== "PGRST202") throw error;
      return rpc("campus_staff_deposits");
    }
  }

  async function staffReportOverview(account, depositRequest, updateList) {
    const overview = document.querySelector("#office-reports");
    const scope = document.querySelector("#office-report-scope");
    const lost = document.querySelector("#office-lost-reports");
    const found = document.querySelector("#office-found-reports");
    if (overview.hidden) {
      overview.hidden = false;
      scope.textContent = account.campus_name;
      lost.replaceChildren(node("p", "Loading lost reports…"));
      found.replaceChildren(node("p", "Loading found reports…"));
    }

    let numbers = new Map();
    const show = (target, rows, empty) => {
      updateList(target, rows, empty, (list, row) => {
        const priority = isDocument(row.category) && row.status !== "returned";
        const meta = [priority ? "Priority document" : null, row.category, row.location, row.incident_date, reportStatus(row)].filter(Boolean);
        const card = details(list, row.title, meta.join(" · "));
        if (numbers.has(row.id)) card.append(node("p", "Report ID: " + numbers.get(row.id)));
        if (row.status === "awaiting_deposit" && account.account_role === "security_official") {
          const link = node("a", "Open Deposit Intake");
          link.href = "#deposit-intake";
          card.append(link);
        }
      });
    };

    try {
      const rows = await rpc("campus_staff_reports");
      numbers = await reportNumbers(rows);
      scope.textContent = account.campus_name;
      found.parentElement.querySelector(".staff-partial-results")?.remove();
      show(lost, rows.filter((row) => row.kind === "lost"), "No lost reports for this university.");
      show(found, rows.filter((row) => row.kind === "found"), "No found reports for this university.");
    } catch (error) {
      if (error.code !== "PGRST202") {
        show(lost, [], error.message || "Could not load lost reports.");
        show(found, [], error.message || "Could not load found reports.");
        return;
      }

      scope.textContent = account.campus_name + " · Open listings only until the staff overview migration is applied.";
      const [lostRows, foundRows, deposits] = await Promise.allSettled([
        rpc("campus_list_reports", { requested_kind: "lost" }),
        rpc("campus_list_reports", { requested_kind: "found" }),
        depositRequest,
      ]);
      if (lostRows.status === "fulfilled") {
        show(lost, lostRows.value.map((row) => ({ ...row, status: "open" })), "No open lost reports for this university.");
      } else {
        show(lost, [], lostRows.reason?.message || "Could not load lost reports.");
      }
      const pending = deposits.status === "fulfilled" ? deposits.value.map((row) => ({ ...row, status: "awaiting_deposit" })) : [];
      const current = foundRows.status === "fulfilled" ? foundRows.value.map((row) => ({ ...row, status: "in_custody" })) : [];
      const merged = [...new Map([...pending, ...current].map((row) => [row.id, row])).values()];
      const incomplete = foundRows.status === "rejected" || deposits.status === "rejected";
      show(found, merged, incomplete ? "Could not load all found report statuses." : "No pending deposits or found items in custody for this university.");
      found.parentElement.querySelector(".staff-partial-results")?.remove();
      if (incomplete && merged.length) {
        const message = node("p", "Some found report statuses could not be loaded.");
        message.className = "hint staff-partial-results";
        found.after(message);
      }
    }
  }

  function staffDesk(account) {
    const security = account.account_role === "security_official";
    const title = security ? "Security Officer Dashboard" : "Main Admin Dashboard";
    document.querySelector("#staff-workspace-title").textContent = title;
    document.querySelector("#staff-workspace-description").textContent = security
      ? "Handle deposits, callbacks, ownership checks, handovers and CCTV review requests."
      : "Oversee campus activity, website settings, staff access and rewards.";
    document.title = title + " | CampusFind";
    document.querySelectorAll("[data-staff-role]").forEach((section) => {
      section.hidden = section.dataset.staffRole !== account.account_role;
    });
    const canReview = security;
    const snapshots = new Map();
    const queues = new Map();
    const refreshStatus = document.querySelector("#office-refresh-status");
    let refreshing = false;

    const updateList = (target, rows, empty, populate) => {
      const snapshot = JSON.stringify(rows.length ? rows : empty);
      if (snapshots.get(target) === snapshot) return;
      target.replaceChildren();
      if (!rows.length) target.append(node("p", empty));
      rows.forEach((row) => populate(target, row));
      snapshots.set(target, snapshot);
    };

    const renderQueue = (selector, rows, empty, populate) => {
      let list = queues.get(selector);
      if (!list) {
        list = node("div");
        list.className = "record-grid";
        document.querySelector(selector).append(list);
        queues.set(selector, list);
      }
      updateList(list, rows, empty, populate);
    };

    if (security) {
      const reportLink = node("a", "Create found report");
      reportLink.className = "button secondary";
      reportLink.href = "report-found.html";
      document.querySelector("#deposit-intake").append(reportLink);
    }
    refreshStatus.hidden = false;

    async function refresh() {
      if (refreshing || document.hidden) return;
      refreshing = true;
      try {
        await load();
        refreshStatus.textContent = "Reports refresh automatically every 15 seconds.";
      } catch {
        refreshStatus.textContent = "Could not refresh the dashboard. It will retry automatically.";
      } finally {
        refreshing = false;
      }
    }

    async function load() {
      const depositRequest = security ? pendingDeposits() : Promise.resolve([]);
      const overview = staffReportOverview(account, depositRequest, updateList);
      if (!canReview) { await overview; return; }

      const [depositResult, claimResult] = await Promise.allSettled([depositRequest, rpc("campus_staff_claims")]);
      const deposits = depositResult.status === "fulfilled" ? depositResult.value : [];
      const claims = claimResult.status === "fulfilled" ? claimResult.value : [];
      const pendingClaims = claims.filter((row) => row.status === "under_review");
      const readyPickups = claims.filter((row) => row.status === "ready_for_pickup");
      document.querySelector("#office-summary").hidden = false;
      document.querySelector("#deposit-count").textContent = depositResult.status === "fulfilled" ? deposits.length : "—";
      document.querySelector("#callback-count").textContent = depositResult.status === "fulfilled" ? deposits.filter((row) => row.contact_requested).length : "—";
      document.querySelector("#claim-count").textContent = claimResult.status === "fulfilled" ? pendingClaims.length : "—";
      document.querySelector("#pickup-count").textContent = claimResult.status === "fulfilled" ? readyPickups.length : "—";
      const visit = (claim, actionName) => rpc("campus_staff_claim_action", { claim_id: claim.id, action_name: actionName });
      if (security) {
        renderQueue("#deposit-intake", deposits, depositResult.status === "rejected" ? "Could not load pending deposits." : "No reports are awaiting deposit.", (list, row) => {
          const card = details(list, row.title, row.location);
          if (row.contact_requested) {
            card.append(node("p", "Finder requested a call to arrange collection."));
            if (/^[0-9]{10,15}$/.test(row.finder_mobile || "")) {
              const phone = node("a", "Call finder: " + row.finder_mobile);
              phone.className = "button secondary";
              phone.href = "tel:" + row.finder_mobile;
              card.append(phone);
            }
          } else {
            card.append(node("p", "Finder plans to drop the item off."));
          }
          card.append(staffAction("Confirm deposit", () => rpc("campus_confirm_deposit", { item_id: row.id })));
        });
        renderQueue("#handover-queue", readyPickups, claimResult.status === "rejected" ? "Could not load pickups." : "No verified claims ready for pickup.", (list, row) => {
          details(list, row.title, row.id).append(staffAction("Confirm in-person handover", () => visit(row, "handover")));
        });
      }
      renderQueue("#claim-review", pendingClaims, claimResult.status === "rejected" ? "Could not load claims." : "No claims awaiting review.", (list, row) => {
        const card = details(list, row.title, "Claimant evidence: " + row.evidence);
        card.append(node("p", "Finder’s identifying clue: " + row.identifying_clue),
          staffAction("Mark physical proof verified", () => visit(row, "verify")),
          staffAction("Reject claim", () => visit(row, "reject")));
      });
      await overview;
    }

    document.addEventListener("visibilitychange", refresh);
    setInterval(refresh, 15000);
    return refresh();
  }

  function addAgent() {
    const search = page === "search.html";
    const form = main.querySelector("form");
    const panel = node("details");
    panel.className = "agent-widget";
    const input = node("textarea");
    input.id = "agent-description";
    input.maxLength = 600;
    const label = node("label", "Describe your item in your language. Only this description is sent to Gemini.");
    label.htmlFor = input.id;
    const action = node("button", search ? "Search my campus" : "Prepare my draft");
    action.type = "button";
    action.className = "button secondary";
    const feedback = node("p");
    feedback.setAttribute("role", "status");
    const launcher = node("summary");
    launcher.setAttribute("aria-label", "CampusFind AI assistant — May I help you?");
    const robot = node("span");
    robot.className = "agent-robot";
    robot.setAttribute("aria-hidden", "true");
    robot.append(node("i"));
    launcher.append(robot, node("span", "May I help you?"));
    const content = node("section");
    content.className = "panel agent-window";
    const close = node("button", "×");
    close.type = "button";
    close.className = "agent-close";
    close.setAttribute("aria-label", "Close assistant");
    const dismiss = () => { panel.open = false; launcher.focus(); };
    close.onclick = dismiss;
    panel.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && panel.open) dismiss();
    });
    const voiceControls = node("div");
    voiceControls.className = "agent-voice";
    const language = node("select");
    language.setAttribute("aria-label", "Voice input language");
    for (const [name, locale] of [["Hindi", "hi-IN"], ["English", "en-IN"], ["Punjabi · ਪੰਜਾਬੀ", "pa-IN"], ["Tamil · தமிழ்", "ta-IN"], ["Telugu · తెలుగు", "te-IN"]]) {
      const option = node("option", name);
      option.value = locale;
      language.append(option);
    }
    const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
    const mic = node("button", "Use microphone");
    mic.type = "button";
    mic.className = "button secondary";
    let listening = null;
    const synthesis = window.speechSynthesis;
    const live = node("button", "Start voice conversation");
    live.type = "button";
    live.className = "button secondary";
    let session = 0;
    let active = false;
    let recorder = null;
    const history = [];
    function voiceError(reason) {
      const messages = {
        "not-allowed": "Microphone access is blocked. Allow Microphone for this site in your browser settings, then retry.",
        "service-not-allowed": "This browser blocked its speech recognition service. Try the live site in Chrome or Edge.",
        "audio-capture": "Microphone unavailable. Check your input device in Windows Settings → System → Sound.",
        "network": "The browser could not reach its speech recognition service.",
        "language-not-supported": "The browser does not support speech recognition in the selected language. Choose another voice language or use device dictation.",
        "no-speech": "No speech was detected. Check the microphone input level and speak after Listening appears.",
        "SecurityError": "Microphone access is blocked by the browser. Check this site's microphone permission.",
      };
      feedback.textContent = (messages[reason] || "Speech recognition could not start (" + reason + ").") +
        " On Windows, you can also press Win + H to dictate into the description.";
      input.focus();
    }
    function endConversation() {
      if (!active) return;
      active = false;
      session++;
      recorder?.abort();
      recorder = null;
      synthesis?.cancel();
      live.textContent = "Start voice conversation";
      mic.disabled = action.disabled = language.disabled = false;
    }
    function listenForTurn(token) {
      if (session !== token || !panel.open) return;
      const recognition = new Recognition();
      recorder = recognition;
      recognition.lang = language.value;
      let spoken = "";
      feedback.textContent = "Listening…";
      recognition.onresult = event => { spoken = event.results[0][0].transcript.trim().slice(0,600); };
      recognition.onerror = event => {
        if (token !== session) return;
        endConversation();
        voiceError(event.error);
      };
      recognition.onend = async () => {
        if (session !== token) return;
        recorder = null;
        if (!spoken) { endConversation(); feedback.textContent = "No speech heard."; return; }
        input.value = spoken;
        feedback.textContent = "Thinking…";
        try {
          const { data, error } = await client.functions.invoke("campus-agent", {
            body: { message: spoken, conversation: true, language: language.value, history: history.slice(-8) },
          });
          if (session !== token) return;
          if (error || !data?.reply) throw new Error();
          history.push({ role: "user", text: spoken }, { role: "model", text: data.reply });
          if (history.length > 8) history.splice(0, 2);
          feedback.textContent = data.reply;
          const speech = new SpeechSynthesisUtterance(data.reply);
          speech.lang = language.value;
          speech.onend = () => listenForTurn(token);
          speech.onerror = () => { if (session === token) endConversation(); };
          synthesis.speak(speech);
        } catch {
          if (session !== token) return;
          endConversation();
          feedback.textContent = "Voice conversation is unavailable. Check the deployed campus-agent version and try again.";
        }
      };
      try { recognition.start(); } catch (error) { endConversation(); voiceError(error.name); }
    }
    live.onclick = () => {
      if (active) { endConversation(); feedback.textContent = "Conversation ended."; return; }
      history.length = 0;
      synthesis.cancel();
      active = true;
      mic.disabled = action.disabled = language.disabled = true;
      hear.hidden = true;
      live.textContent = "End conversation";
      listenForTurn(++session);
    };
    voiceControls.append(language);
    if (Recognition) {
      voiceControls.append(mic);
      if (synthesis) voiceControls.append(live);
      mic.onclick = () => {
        if (listening) { listening.stop(); return; }
        synthesis?.cancel();
        const recognition = new Recognition();
        recognition.lang = language.value;
        recognition.onresult = (event) => {
          if (!panel.open || listening !== recognition) return;
          input.value = (input.value.trim() + " " + event.results[0][0].transcript).trim().slice(0, input.maxLength);
          feedback.textContent = "Review your words, then choose " + action.textContent + ".";
        };
        recognition.onerror = (event) => {
          if (!panel.open || event.error === "aborted") return;
          voiceError(event.error);
        };
        recognition.onend = () => {
          listening = null;
          live.disabled = false;
          mic.textContent = "Use microphone";
          action.disabled = false;
        };
        try {
          recognition.start();
          listening = recognition;
          live.disabled = true;
          mic.textContent = "Stop listening";
          action.disabled = true;
          feedback.textContent = "Listening…";
        } catch (error) { voiceError(error.name); }
      };
    } else {
      voiceControls.append(node("small", "Voice input is unavailable in this browser. You can type your description."));
    }
    const hear = node("button", "Listen to reply");
    hear.type = "button";
    hear.className = "button secondary";
    hear.hidden = true;
    hear.onclick = () => {
      synthesis.cancel();
      const speech = new SpeechSynthesisUtterance(feedback.textContent);
      speech.lang = "en-IN";
      synthesis.speak(speech);
    };
    panel.addEventListener("toggle", () => {
      if (!panel.open) { endConversation(); listening?.abort(); synthesis?.cancel(); }
    });
    window.addEventListener("pagehide", endConversation);
    content.append(node("h2", "CampusFind AI assistant"), close, label, input, voiceControls, action, feedback, hear);
    panel.append(launcher, content);
    main.append(panel);
    action.onclick = async () => {
      if (!input.value.trim()) { input.focus(); return; }
      action.disabled = true;
      mic.disabled = true;
      live.disabled = true;
      hear.hidden = true;
      synthesis?.cancel();
      feedback.textContent = "Reading your description…";
      try {
        const { data, error } = await client.functions.invoke("campus-agent", { body: { message: input.value.trim() } });
        if (error || !data) {
          const status = error?.context?.status;
          feedback.textContent = ({
            401: "AI sign-in check failed (401). Sign in again and retry.",
            403: "AI campus access check failed (403).",
            404: "The campus-agent function could not be found (404).",
            429: "Gemini quota reached (429). Please try again later.",
            503: "The AI service could not complete the request (503).",
          })[status] || "Could not reach the AI function. Check your connection and retry.";
          return;
        }
        if (search) {
          if (!data.keyword) { feedback.textContent = "Please include the item name."; return; }
          form.reset();
          form.elements.keyword.value = data.keyword;
          form.requestSubmit();
          feedback.textContent = "Campus search started for " + data.keyword + ".";
        } else {
          for (const [field, key] of Object.entries({ "item-name":"title", location:"location", color:"color", description:"description" })) {
            const control = form.elements[field];
            if (!control.value && data[key]) control.value = data[key].slice(0, control.maxLength);
          }
          feedback.textContent = "Review the details below and complete the required fields.";
        }
      } catch { feedback.textContent = "AI is unavailable. You can continue with the form below."; }
      finally { action.disabled = false; mic.disabled = false; live.disabled = false; hear.hidden = !synthesis; }
    };
  }

  async function start() {
    const { data, error } = await client.auth.getUser();
    if (error || !data.user) {
      if (!workspace) {
        main.querySelector("#lost-listings")?.replaceChildren();
        main.querySelector("#results")?.parentElement.querySelector(".notice")?.remove();
        signInNotice();
      }
      return;
    }
    if (workspace && sessionStorage.getItem("campusfind-demo-mode") === "yes") return;
    const [account] = await rpc("campus_account_scope");
    if (!account) {
      notice("No university is assigned to this verified account. Contact your CampusFind administrator.");
      return;
    }
    if (!workspace) notice("University: " + account.campus_name);
    if (page === "search.html" || page === "lost-listings.html") await listings(account);
    if (page === "report-lost.html" || page === "report-found.html") report(account, data.user);
    if (page === "claim.html") claim(account);
    if (account.account_role === "student" && ["search.html", "report-lost.html"].includes(page)) addAgent();
    if (page === "dashboard.html" && account.account_role === "student") await studentDashboard(account);
    if (page === "staff.html" && account.account_role !== "student") await staffDesk(account);
  }

  start().catch(fail);
})();
