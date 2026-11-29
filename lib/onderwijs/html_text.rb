require "nokogiri"

module Onderwijs
  # Converts the HTML (with embedded MathML) used in goal texts into plain text.
  module HtmlText
    BLOCK_TAGS = %w[p div br li ul ol tr table h1 h2 h3 h4 h5 h6].freeze

    module_function

    def convert(html, max_length: nil)
      return nil if html.nil?

      text = render(Nokogiri::HTML.fragment(html.to_s))
      text = text.gsub("\u00A0", " ").gsub(/[ \t]+/, " ").gsub(/ *\n */, "\n").gsub(/\n{3,}/, "\n\n").strip
      return nil if text.empty?
      return text if max_length.nil? || text.length <= max_length

      "#{text[0, max_length - 1].rstrip}…"
    end

    def render(node)
      node.children.map { |child| render_node(child) }.join
    end

    def render_node(node)
      return node.text if node.text?
      return "" unless node.element?

      case node.name
      when "math" then render_math(node)
      when "br" then "\n"
      when "li" then "\n- #{render(node).strip}"
      when "a" then render_link(node)
      when "script", "style" then ""
      else
        content = render(node)
        BLOCK_TAGS.include?(node.name) ? "\n#{content}\n" : content
      end
    end

    def render_link(node)
      label = render(node).strip
      href = node["href"].to_s
      href.start_with?("http") && label != href ? "#{label} (#{href})" : label
    end

    def render_math(node)
      case node.name
      when "mfrac"
        parts = node.element_children.map { |c| render_math(c) }
        parts.size == 2 ? "#{parts[0]}/#{parts[1]}" : parts.join
      when "msup"
        base, exp = node.element_children.map { |c| render_math(c) }
        "#{base}^#{exp}"
      when "msub"
        base, sub = node.element_children.map { |c| render_math(c) }
        "#{base}_#{sub}"
      when "msqrt" then "√(#{node.element_children.map { |c| render_math(c) }.join})"
      else
        node.element_children.empty? ? node.text.strip : node.element_children.map { |c| render_math(c) }.join
      end
    end
  end
end
