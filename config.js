/* ============================================================
   拾拾室內設計｜案件進度表 — Supabase 連線設定
   ------------------------------------------------------------
   請把下面兩個值換成你自己的 Supabase 專案設定：
   Supabase Dashboard → 你的專案 → Project Settings → API
     - SUPABASE_URL：    「Project URL」（例如 https://xxxx.supabase.co）
     - SUPABASE_ANON_KEY：「anon / public」金鑰（新版介面可能叫
                          publishable key，開頭是 sb_publishable_）

   安全說明：
   - anon / publishable 金鑰本來就是設計給前端公開使用的，
     它能存取什麼完全由資料庫的 RLS（Row Level Security）政策決定；
     本專案的 schema.sql 已開啟 RLS，每位使用者只能讀寫自己的資料，
     所以把這個金鑰放在 GitHub Pages 上是安全的。
   - 絕對不要把 service_role 金鑰（新版叫 secret key）填在這裡！
     那把金鑰可以繞過所有 RLS，等於把整個資料庫公開。
   ============================================================ */
window.APP_CONFIG = {
  SUPABASE_URL: "https://hzgmrydgvqfficasarsw.supabase.co",
  SUPABASE_ANON_KEY: "sb_publishable_kEA70NbvYbwWXxMXfWPC_A__ZpGQJhb"
};
