// Shared helpers for every Twin Jewels page (needs supabase-js + config.js loaded first)
const sb = supabase.createClient(TJ_CONFIG.SUPABASE_URL, TJ_CONFIG.SUPABASE_ANON_KEY);
const money = n => "Rs. " + Number(n).toLocaleString("en-PK");
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const $ = (s, r = document) => r.querySelector(s);
const PLACEHOLDER = "images/logo.jpg";

async function getUser() { const { data } = await sb.auth.getSession(); return data.session?.user || null; }
async function isAdmin(u) {
  if (!u) return false;
  const { data } = await sb.from("admins").select("user_id").eq("user_id", u.id).maybeSingle();
  return !!data;
}
function toast(msg, bad) {
  let t = $("#tj-toast"); if (!t) { t = document.createElement("div"); t.id = "tj-toast"; document.body.appendChild(t); }
  t.textContent = msg; t.className = "show" + (bad ? " bad" : "");
  clearTimeout(t._h); t._h = setTimeout(() => t.className = "", 3200);
}
function configured() { return !TJ_CONFIG.SUPABASE_URL.includes("YOUR-PROJECT"); }

// Navbar: same links + login/cart/account area on every page
async function initNav() {
  const nl = $(".navlink");
  if (nl) nl.innerHTML = `<a href="index.html">HOME</a><a href="shop.html">SHOP</a><a href="shop.html?cat=Rings">RINGS</a><a href="shop.html?cat=Earrings">EARRINGS</a><a href="shop.html?cat=Necklaces">NECKLACES</a><a href="shop.html?cat=Bracelets">BRACELETS</a><a href="about.html">ABOUT US</a>`;
  const nav = $(".navbar"); if (!nav) return;
  const box = document.createElement("div"); box.className = "authbox"; nav.appendChild(box);
  const u = await getUser();
  if (!u) { box.innerHTML = `<a href="login.html">LOGIN</a><a href="signup.html" class="gold">SIGN UP</a>`; return; }
  const admin = await isAdmin(u);
  box.innerHTML = `${admin ? '<a href="admin.html" class="gold">DASHBOARD</a>' : ""}<a href="cart.html">🛒 CART <b id="cart-count">0</b></a><a href="account.html">MY ACCOUNT</a><a href="#" id="logout">LOGOUT</a>`;
  $("#logout").onclick = async e => { e.preventDefault(); await sb.auth.signOut(); location.href = "index.html"; };
  refreshCartCount();
}
async function refreshCartCount() {
  const { data } = await sb.from("cart_items").select("quantity");
  const el = $("#cart-count"); if (el) el.textContent = (data || []).reduce((s, r) => s + r.quantity, 0);
}

// Product card (home + shop)
function productCard(p) {
  const out = p.stock_quantity <= 0;
  const status = out ? `<span class="tag out">Out of stock</span>` : p.stock_quantity <= 3 ? `<span class="tag low">Only ${p.stock_quantity} left</span>` : `<span class="tag in">In stock</span>`;
  return `<div class="pcard">
    <img src="${esc(p.image || PLACEHOLDER)}" alt="${esc(p.product_name)}" loading="lazy" onerror="this.src='${PLACEHOLDER}'">
    <h3>${esc(p.product_name)}</h3>
    <small>${esc(p.categories?.category_name || "")}</small>
    <p class="desc">${esc(p.description || "")}</p>
    <p class="price">${money(p.price)}</p>${status}
    <button ${out ? "disabled" : ""} onclick="addToCart(${p.product_id})">${out ? "Sold out" : "Add to cart"}</button></div>`;
}
async function addToCart(pid) {
  const u = await getUser();
  if (!u) { location.href = "login.html?next=" + encodeURIComponent(location.pathname.split("/").pop() + location.search); return; }
  const { data: cart, error: e1 } = await sb.from("cart").select("cart_id").single();
  if (e1) return toast("Could not open your cart: " + e1.message, true);
  const { data: ex } = await sb.from("cart_items").select("cart_item_id,quantity").eq("cart_id", cart.cart_id).eq("product_id", pid).maybeSingle();
  const { error } = ex
    ? await sb.from("cart_items").update({ quantity: ex.quantity + 1 }).eq("cart_item_id", ex.cart_item_id)
    : await sb.from("cart_items").insert({ cart_id: cart.cart_id, product_id: pid, quantity: 1 });
  if (error) return toast(error.message, true);
  toast("Added to cart ✓"); refreshCartCount();
}
function footerHTML() {
  return `<div class="footer-container"><div class="footer-column"><h4>Help & Support</h4><a href="help.html#faq">FAQ</a><a href="help.html#return">Return & Exchange</a><a href="help.html#contact">Contact Support</a></div>
  <div class="footer-column"><h4>Shop</h4><a href="shop.html?cat=Rings">Rings</a><a href="shop.html?cat=Earrings">Earrings</a><a href="shop.html?cat=Necklaces">Necklaces</a><a href="shop.html?cat=Bracelets">Bracelets</a></div>
  <div class="footer-column"><h4>Contact Us</h4><p>Lahore, Pakistan</p><p>support@twinjewels.com</p></div></div>
  <div class="footer-bottom"><p>© 2026 TWIN JEWELS. Crafted with ♥ in Pakistan. All rights reserved.</p></div>`;
}
document.addEventListener("DOMContentLoaded", () => {
  const f = $("#site-footer"); if (f) f.innerHTML = footerHTML();
  if (!configured()) document.body.insertAdjacentHTML("afterbegin", `<div class="setup-warn">Open <b>config.js</b> and paste your Supabase URL and anon key.</div>`);
  initNav();
});
