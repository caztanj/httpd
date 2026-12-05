html_template :: (template: string, values: Table(string, string), escape := true) -> string {
    return html_template(template, values, (key: string, values: Table(string, string)) -> string {
        found, value := table_find(*values, key);
        if !found return tprint("<'%' NOT FOUND>", key);
        return value;
    }, escape = escape);
}

html_template :: (template: string, user_data: $T, fn: (string, T) -> string, escape := true) -> string {
    b: String_Builder;
    b.allocator = temp;

    current := template;
    while true {
        start := find_index_from_left(current, "{{");
        if start == -1 {
            append(*b, current);
            break;
        }

        end := find_index_from_left(current, "}}", start + 2);
        if end == -1 {
            append(*b, current);
            break;
        }

        append(*b, slice(current, 0, start));

        middle := trim(slice(current, start + 2, end - start - 2));
        found_pipe, variable_part, filters_part := split_from_left(middle, "|");

        value := fn(trim(variable_part), user_data);
        if found_pipe value = apply_filters(value, filters_part);

        if escape append_safe_html(*b, value);
        else      append(*b, value);

        current = slice(current, end + 2, current.count - end - 2);
    }

    return builder_to_string(*b);
}

html_template_from_file :: (path: string, values: Table(string, string), escape := true) -> error: bool, string {
    template, success := read_entire_file(path,, temp);
    if !success return true, "";

    return false, html_template(template, values, escape = escape);
}

html_template_from_file :: (path: string, user_data: $T, fn: (string, T) -> string, escape := true) -> error: bool, string {
    template, success := read_entire_file(path,, temp);
    if !success return true, "";

    return false, html_template(template, user_data, fn, escape = escape);
}

html_environment_template :: (template: string, escape := true, caller := #scope_caller) -> string #expand {
    evaluation_scope :: #scope_make(caller);

    b: String_Builder;
    b.allocator = temp;

    #insert -> string {
        code: String_Builder;
        code.allocator = temp;

        cursor: s64 = 0;
        while cursor < template.count {
            start := find_index_from_left(template, "{{", cursor);
            if start == -1 {
                print_to_builder(*code, "append(*b, slice(template, %, %));\n", cursor, template.count - cursor);
                break;
            }

            end := find_index_from_left(template, "}}", start + 2);
            if end == -1 {
                print_to_builder(*code, "append(*b, slice(template, %, %));\n", cursor, template.count - cursor);
                break;
            }

            if start > cursor {
                print_to_builder(*code, "append(*b, slice(template, %, %));\n", cursor, start - cursor);
            }

            middle := trim(slice(template, start + 2, end - start - 2));
            found_pipe, expression_part, filters_part := split_expression_and_filters(middle);
            expression := trim(expression_part);

            if expression.count > 0 {
                semicolon := ifx ends_with(expression, ";") then "" else ";";

                print_to_builder(*code, #string JAI
{
    value := #insert,scope(evaluation_scope) "%%";
    append_template_value(*b, value, escape, "%", %);
}
JAI, escape_string(expression), semicolon, escape_string(filters_part), found_pipe);
            }

            cursor = end + 2;
        }

        return builder_to_string(*code,, temp);
    };

    return builder_to_string(*b);
}

safe_html :: (attribute: string) -> string {
    for i: 0..attribute.count-1 {
        c := attribute[i];
        if c == 0 || c == "\"" || c == "&" || c == "'" || c == "+" || c == "<" || c == ">" {
            builder: String_Builder;
            builder.allocator = temp;

            append_safe_html(*builder, attribute);

            return builder_to_string(*builder);
        }
    }

    return attribute;
}

register_filter :: (name: string, filter: Filter_Function) {
    table_set(*registered_filters, name, filter);
}

Filter_Function :: #type (string) -> string;

registered_filters: Table(string, Filter_Function);

#scope_module

append_safe_html :: (builder: *String_Builder, attribute: string) {
    last_index := 0;

    for i: 0..attribute.count-1 {
        c := attribute[i];

        if c == 0 || c == "\"" || c == "&" || c == "'" || c == "+" || c == "<" || c == ">" {
            if i > last_index {
                append(builder, slice(attribute, last_index, i - last_index));
            }

            if c == {
                case 0;    append(builder, "\xef\xbf\xbd");
                case "\""; append(builder, "&#34;");
                case "&";  append(builder, "&amp;");
                case "'";  append(builder, "&#39;");
                case "+";  append(builder, "&#43;");
                case "<";  append(builder, "&lt;");
                case ">";  append(builder, "&gt;");
            }

            last_index = i + 1;
        }
    }

    if last_index < attribute.count {
        append(builder, slice(attribute, last_index, attribute.count - last_index));
    }
}

apply_filters :: (initial_value: string, filters_part: string) -> string {
    value     := initial_value;
    remaining := filters_part;

    while true {
        found_pipe, filter_name, rest := split_from_left(remaining, "|");

        found_filter, filter_function := table_find(*registered_filters, trim(filter_name));
        if found_filter value = filter_function(value);

        if !found_pipe break;
        remaining = rest;
    }

    return value;
}

append_template_value :: (b: *String_Builder, value: Any, escape: bool, filters_part: string, has_filters: bool) {
    s: string;
    if value.type == type_info(string) {
        s = (cast(*string) value.value_pointer).*;
    } else if !escape && !has_filters {
        print_to_builder(b, "%", value);
        return;
    } else {
        s = tprint("%", value);
    }

    if has_filters s = apply_filters(s, filters_part);

    if escape append_safe_html(b, s);
    else      append(b, s);
}

split_expression_and_filters :: (s: string) -> found: bool, left: string, right: string {
    in_string := false;
    depth     := 0;
    i         := 0;

    while i < s.count {
        c := s[i];

        if in_string {
            if c == "\\" {
                i += 2;
                continue;
            }

            if c == "\"" in_string = false;
        } else if c == "\"" {
            in_string = true;
        } else if c == "(" || c == "[" || c == "{" {
            depth += 1;
        } else if (c == ")" || c == "]" || c == "}") && depth > 0 {
            depth -= 1;
        } else if c == "|" && depth == 0 {
            if i + 1 < s.count && s[i + 1] == "|" {
                i += 2;
                continue;
            }

            return true, slice(s, 0, i), slice(s, i + 1, s.count - i - 1);
        }

        i += 1;
    }

    return false, s, "";
}

escape_string :: (s: string) -> string {
    b: String_Builder;
    b.allocator = temp;

    for i: 0..s.count-1 {
        c := s[i];
        if c == {
            case "\\"; append(*b, "\\\\");
            case "\""; append(*b, "\\\"");
            case "\n"; append(*b, "\\n");
            case "\r"; append(*b, "\\r");
            case "\t"; append(*b, "\\t");
            case 0;    append(*b, "\\0");
            case;      append(*b, c);
        }
    }

    return builder_to_string(*b,, temp);
}

#import "Basic";
#import "File";
#import "Hash_Table";
#import "String";
