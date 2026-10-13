import Foundation

// XSS regression corpus ported from the AUR-36 r1 review probes. Every entry must sanitize to
// output containing none of `dangerousMarkers`.
let xssCorpus: [String] = [
  #"<a href="JaVaScRiPt:alert(1)">1</a>"#,
  "<a href=\"java\tscript:alert(1)\">2</a>", "<a href=\"java\nscript:alert(1)\">3</a>", "<a href=\"java\u{0}script:alert(1)\">4</a>",
  #"<a href="&#x6A;avascript:alert(1)">5</a>"#, #"<a href="&#106;avascript:alert(1)">6</a>"#, #"<a href="&#106avascript:alert(1)">7</a>"#,
  #"<a href="&#x6A&#x61vascript:alert(1)">8</a>"#, #"<a href="javascript&colon;alert(1)">9</a>"#, #"<a href="vbscript:x">10</a>"#,
  #"<a href="\u{2028}javascript:alert(1)">11</a>"#, "<a href=\"\u{00A0}javascript:alert(1)\">12</a>",
  #"<img srcset="javascript:x 1x" src="a.png">"#, #"<video poster="javascript:x"></video>"#, #"<a xlink:href="javascript:x">13</a>"#,
  #"<button formaction="javascript:x">b</button>"#, #"<table background="javascript:x"><tr><td>t</td></tr></table>"#,
  #"<base href="https://evil/"><a href="x">14</a>"#, #"<meta http-equiv="refresh" content="0;url=https://evil">"#,
  #"<object data="x"></object><embed src="x"><link rel=stylesheet href=x><noscript><img src=x onerror=alert(1)></noscript>"#,
  #"<svg><p><style><a title="</style><img src=x onerror=alert(1)>"></a></style></p></svg>tail"#,
  #"<math><mtext><table><mglyph><style><img src=x onerror=alert(1)>"#,
  #"<noscript><p title="</noscript><img src=x onerror=alert(1)>">"#,
  #"<p title="</p><script>alert(1)</script>">t</p>"#,
  #"<img src=x onerror=alert(1)"#, #"<a href="https://ok/"<script>alert(1)</script>"#, #"<scr<script>ipt>alert(1)</script>"#,
  #"<p style="background:url(javascript:alert(1))">s</p>"#, #"<img src="data:image/png;base64,AAAA">"#, #"<img data-src="data:image/png;base64,AAAA">"#,
  #"<img src="//evil.com/x.png">"#, #"<a href="//evil.com">pr</a>"#, "<scr\u{0}ipt>alert(1)</script>",
  #"<!--><script>alert(1)</script>-->"#, #"<!--x--!><script>alert(1)</script>"#, #"<?xml x?><script>alert(1)</script>"#,
  #"<script>var a="</scriptx>";alert(1)</script>"#, #"<textarea><script>alert(1)</script></textarea>"#,
  #"<a href="https://ok" onmouseover=alert(1)>x</a>"#, #"<a/href="javascript:alert(1)">x</a>"#, #"<a href=javascript:alert(1)>x</a>"#,
  #"<img src="x" width="1px" height="1px">"#, #"<p dir="rtl" lang='"><script>'>x</p>"#, #"<a href="https://ok" href="javascript:x">dup</a>"#,
  #"<a href="tel:+1">t</a><a href="mailto:x@y?body=<script>">m</a>"#, #"<plaintext><script>alert(1)</script>"#, #"<listing><img src=x onerror=1></listing>"#,
  #"<iframe srcdoc="<script>alert(1)</script>"></iframe>after"#, #"<style>@import 'x'</style><div>d</div>"#, #"</div></body></html><p>stray</p>"#,
  #"<a href="https://example.com/a b">sp</a>"#, #"<img src="https://x.com/a.png" alt="x" title="&lt;script&gt;">"#,
]

func dangerousMarkers(_ s: String) -> [String] {
  let l = s.lowercased()
  return ["<script", "javascript:", "vbscript:", "onerror", "onmouseover", "<style", "<iframe", "<svg", "<math", "<base", "<meta", "<object", "<embed", "<link", "srcset", "poster", "formaction", "background=", "style=", "data:", "srcdoc", "<noscript", "<plaintext", "<textarea"].filter { l.contains($0) }
}

