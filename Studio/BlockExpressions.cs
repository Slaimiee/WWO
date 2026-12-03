using System.Globalization;
using System.Text;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private sealed class Expression(char kind, string value = "", params Expression[] operands)
    {
        public char Kind { get; } = kind;
        public string Value { get; set; } = value;
        public Expression[] Operands { get; } = operands;

        public string Encode()
        {
            var output = new StringBuilder("@");
            Write(this);
            return output.ToString();

            void Write(Expression expression)
            {
                output.Append(expression.Kind).Append(expression.Value.Length.ToString(CultureInfo.InvariantCulture))
                    .Append(':').Append(expression.Value);
                foreach (var child in expression.Operands)
                    Write(child);
            }
        }

        public static Expression Decode(string text, char literal = 'n')
        {
            if (!text.StartsWith('@'))
                return text.StartsWith('$') && literal == 'n'
                    ? new Expression(text == "$elapsed" ? 'e' : 'v', text == "$elapsed" ? "" : text[1..])
                    : new Expression(literal, text);
            var offset = 1;
            var result = Read(0);
            if (offset != text.Length)
                throw new InvalidOperationException("Dữ liệu biểu thức có phần dư.");
            return result;

            Expression Read(int depth)
            {
                if (depth > 12 || offset >= text.Length)
                    throw new InvalidOperationException("Biểu thức bị thiếu hoặc lồng quá sâu.");
                var kind = text[offset++];
                var separator = text.IndexOf(':', offset);
                if (separator < 0 || !int.TryParse(text.AsSpan(offset, separator - offset), out var length)
                    || length < 0 || length > text.Length - separator - 1)
                    throw new InvalidOperationException("Dữ liệu biểu thức không hợp lệ.");
                var value = text.Substring(separator + 1, length);
                offset = separator + 1 + length;
                var count = kind switch { 'c' or 'j' or 'r' or 'p' => 2, '!' => 1, _ => 0 };
                var children = new Expression[count];
                for (var index = 0; index < count; index++)
                    children[index] = Read(depth + 1);
                return new Expression(kind, value, children);
            }
        }
    }
}
