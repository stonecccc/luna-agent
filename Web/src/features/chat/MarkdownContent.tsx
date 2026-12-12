import { memo, useState } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { Check, Copy } from "lucide-react";

function CodeBlock({ children, className }: { children?: React.ReactNode; className?: string }) {
  const [copied, setCopied] = useState(false);
  const text = String(children ?? "").replace(/\n$/, "");
  const isInline = !className && !text.includes("\n");

  if (isInline) {
    return <code>{children}</code>;
  }

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1600);
    } catch (err) {
      console.warn("[luna-web] clipboard write failed", err);
    }
  };

  return (
    <div className="relative my-2.5">
      <button
        type="button"
        onClick={handleCopy}
        aria-label="复制代码"
        className="luna-pressable absolute right-2.5 top-2.5 flex items-center gap-1 rounded-lg px-2 py-1 text-[11px]"
        style={{
          background: "var(--luna-surface-elevated)",
          color: "var(--luna-text-secondary)",
        }}
      >
        {copied ? <Check className="h-3.5 w-3.5" /> : <Copy className="h-3.5 w-3.5" />}
        <span>{copied ? "已复制" : "复制"}</span>
      </button>
      <pre>
        <code className={className}>{text}</code>
      </pre>
    </div>
  );
}

export const MarkdownContent = memo(function MarkdownContent({ content }: { content: string }) {
  return (
    <div className="luna-markdown">
      <ReactMarkdown
        remarkPlugins={[remarkGfm]}
        components={{
          code: ({ className, children }) => (
            <CodeBlock className={className}>{children}</CodeBlock>
          ),
          a: ({ href, children }) => (
            <a href={href} target="_blank" rel="noopener noreferrer">
              {children}
            </a>
          ),
        }}
      >
        {content}
      </ReactMarkdown>
    </div>
  );
});
