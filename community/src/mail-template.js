// 与博客共用印章、纸色和陶红。邮件客户端可能禁图，站名和正文始终是文字。
const brand = '胜屿';
const brandEn = 'Shengyu';
const sans = "'Segoe UI', 'PingFang SC', 'Microsoft YaHei', Arial, sans-serif";
const serif = "'Songti SC', 'STSong', 'Noto Serif SC', Georgia, serif";

function escapeHtml(value) {
  return value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;').replaceAll("'", '&#39;');
}

export function reviewMail(site, link, id) {
  return letter(site, link, {
    section: '留言审核', sectionEn: 'Moderation',
    subject: '博客有新留言待审核', titleEn: 'A new comment is awaiting review',
    action: '前往审核', actionEn: 'Review comment',
    note: `请登录评论后台，查看编号为 #${id} 的留言或回复。审核通过后，读者就能看到它。`,
    noteEn: `Sign in to review comment #${id}. It will appear on the blog once you approve it.`,
    footer: '你是博客管理员，因此会收到新留言提醒。',
    footerEn: 'You receive these alerts as the blog administrator.'
  });
}

export function replyMail(site, link, row) {
  const body = Array.from(row.body.trim());
  const excerpt = body.slice(0, 160).join('') + (body.length > 160 ? '…' : '');
  return letter(site, link, {
    section: row.page_key === 'guestbook' ? '留言板' : '文章评论',
    sectionEn: row.page_key === 'guestbook' ? 'Guestbook' : 'Post comments',
    subject: row.is_author ? '博主回复了你的留言' : '你的留言有了新回复',
    titleEn: row.is_author ? 'The blog author replied to your comment' : 'Someone replied to your comment',
    action: '查看回复', actionEn: 'View reply',
    note: '这条回复已公开。点下方按钮，回到博客继续聊。',
    noteEn: 'The reply is now public. Visit the blog to continue the conversation.',
    excerpt,
    footer: '你收到这封邮件，是因为你在留言时勾选了「回复时邮件通知我」。',
    footerEn: 'You asked to be notified when someone replies to this comment.'
  });
}

function letter(site, link, copy) {
  const home = new URL('/', site);
  const logo = new URL('/apple-touch-icon.png', home);
  const href = escapeHtml(link.href);
  const { subject, titleEn, section, sectionEn, note, noteEn, action, actionEn, excerpt, footer, footerEn } = copy;
  const text = [
    `${brand} ${brandEn}  ·  ${section} / ${sectionEn}`,
    subject + '\n' + titleEn,
    excerpt && '> ' + excerpt.replaceAll('\n', '\n> '),
    note + '\n' + noteEn,
    action + ' / ' + actionEn + '\n' + link.href,
    footer + '\n' + footerEn
  ].filter(Boolean).join('\n\n');

  // 表格布局和内联样式兼容常用邮箱。只有已公开的回复能进入引文，按纯文本转义。
  const html = `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${subject}</title>
  <style>
    @media only screen and (max-width: 520px) {
      .page { padding: 12px 8px !important; }
      .paper { padding: 24px 18px !important; }
      h1 { font-size: 23px !important; }
    }
  </style>
</head>
<body style="margin:0;padding:0;background:#f1ede5;color:#1a1917;font-family:${sans}">
  <div style="display:none;max-height:0;overflow:hidden;mso-hide:all">${titleEn}. ${note}</div>
  <table role="presentation" width="100%" border="0" cellspacing="0" cellpadding="0" bgcolor="#f1ede5">
    <tr><td align="center" class="page" style="padding:36px 12px">
      <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" bgcolor="#faf8f3" style="max-width:572px;border:1px solid #e6dfd2;border-radius:12px">
        <tr><td class="paper" style="padding:34px 40px;text-align:left;font-family:${sans};color:#1a1917">
          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0">
            <tr>
              <td width="55" valign="middle"><img src="${escapeHtml(logo.href)}" width="44" height="44" alt="屿" style="display:block;border:1px solid #e6dfd2;border-radius:9px"></td>
              <td valign="middle" style="font-size:20px;font-family:${serif};font-weight:700">${brand} <span lang="en" style="font:15px ${sans};color:#645f56">${brandEn}</span></td>
              <td valign="middle" align="right" style="font-size:13px;color:#645f56">${section}<br><span lang="en">${sectionEn}</span></td>
            </tr>
          </table>
          <div style="border-top:1px solid #e6dfd2;margin:22px 0 28px"></div>
          <h1 style="margin:0;font-size:26px;line-height:1.45;font-weight:600;color:#1a1917">${subject}</h1>
          <p lang="en" style="margin:4px 0 22px;color:#645f56;font-size:16px;line-height:1.5">${titleEn}</p>
          ${excerpt ? `<blockquote dir="auto" style="margin:0 0 22px;padding:12px 16px;background:#f5efe5;border-left:3px solid #b0472b;color:#393731;font-size:16px;line-height:1.7;overflow-wrap:anywhere;word-break:break-word">${escapeHtml(excerpt).replace(/\r?\n/g, '<br>')}</blockquote>` : ''}
          <p style="margin:0 0 5px;font-size:16px;line-height:1.75">${note}</p>
          <p lang="en" style="margin:0 0 22px;font-size:15px;line-height:1.6;color:#534e46">${noteEn}</p>
          <table role="presentation" border="0" cellspacing="0" cellpadding="0">
            <tr><td bgcolor="#b0472b" style="border-radius:7px;text-align:center">
              <a href="${href}" style="display:inline-block;padding:12px 20px;color:#ffffff;font-family:${sans};font-size:15px;line-height:1.5;font-weight:600;text-decoration:none">${action} · <span lang="en">${actionEn}</span></a>
            </td></tr>
          </table>
          <div style="margin-top:30px;padding-top:18px;border-top:1px solid #e6dfd2;color:#645f56;font-size:13px;line-height:1.6">
            ${footer}<br><span lang="en">${footerEn}</span>
            <p style="margin:16px 0 0"><a href="${escapeHtml(home.href)}" style="color:#b0472b;text-decoration:none">${brand}的自留岛 · <span lang="en">My Own Isle</span></a></p>
          </div>
        </td></tr>
      </table>
    </td></tr>
  </table>
</body>
</html>`;
  return { subject, text, html };
}
