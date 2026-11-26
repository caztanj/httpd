sse_init :: (server: *Http_Server, request: Http_Request) -> error: bool {
    if request.method != .GET return true;

    client := find_client(server, request.client_id);
    if client == null return true;

    HEADERS :: #run -> string {
        b: String_Builder;

        append(*b, "HTTP/1.1 200 OK\r\n");
        append(*b, "Content-Type: text/event-stream\r\n");
        append(*b, "Cache-Control: no-cache\r\n");
        append(*b, "Connection: keep-alive\r\n");
        append(*b, "X-Content-Type-Options: nosniff\r\n");
        append(*b, "X-Accel-Buffering: no\r\n");
        append(*b, "\r\n");

        return builder_to_string(*b);
    }

    if !can_queue_send_bytes(client, HEADERS.count) {
        close(server, client);
        return true;
    }

    append_to(*client.send_buffer, HEADERS);

    client.type               = .SSE;
    client.read_buffer_offset = 0;
    array_reset(*client.read_buffer);

    send_to_client(server, request.client_id);

    return false;
}

sse_send :: (server: *Http_Server, client_id: Socket.Socket, data: string, event := "message", id := "") -> closed: bool {
    client := find_client(server, client_id);
    if client == null || client.type != .SSE || client.close_after_send return true;

    total_size := sse_message_size(data, event, id);

    if !can_queue_send_bytes(client, total_size) {
        client.close_after_send = true;
        close(server, client);

        return true;
    }

    buffer := *client.send_buffer;

    write_field :: (prefix: string, value: string) #expand {
        if value {
            append_to(buffer, prefix);
            append_sanitized(buffer, value);
            append_to(buffer, "\n");
        }
    }

    write_field("event: ", event);
    write_field("id: ", id);

    t     := data.data;
    max_t := t + data.count;
    start := t;

    write_data_line :: (start: *u8, end: *u8) #expand {
        line: string;
        line.data = start;
        line.count = end - start;
        append_to(buffer, "data: ");
        append_to(buffer, line);
        append_to(buffer, "\n");
    }

    while t < max_t {
        if t.* == NEWLINE || t.* == CARRIAGE_RETURN {
            write_data_line(start, t);

            if t.* == CARRIAGE_RETURN && t + 1 < max_t && (t + 1).* == NEWLINE t += 1;

            start = t + 1;
        }

        t += 1;
    }

    if start < max_t write_data_line(start, max_t);

    append_to(buffer, "\n");

    return send_to_client(server, client_id);
}

sse_send_comment :: (server: *Http_Server, client_id: Socket.Socket, comment: string) -> closed: bool {
    client := find_client(server, client_id);
    if client == null || client.type != .SSE || client.close_after_send return true;

    total_size := 1 + sanitized_length(comment) + 2;

    if !can_queue_send_bytes(client, total_size) {
        client.close_after_send = true;
        close(server, client);

        return true;
    }

    buffer := *client.send_buffer;

    append_to(buffer, ":");
    append_sanitized(buffer, comment);
    append_to(buffer, "\n\n");

    return send_to_client(server, client_id);
}

#scope_file

sanitized_length :: inline (s: string) -> int {
    count := 0;

    for s {
        if it != NEWLINE && it != CARRIAGE_RETURN count += 1;
    }

    return count;
}

sse_message_size :: (data: string, event: string, id: string) -> int {
    total_size := 1;

    if event total_size += "event: ".count + sanitized_length(event) + 1;
    if id    total_size += "id: ".count    + sanitized_length(id)    + 1;

    t     := data.data;
    max_t := t + data.count;
    start := t;

    while t < max_t {
        if t.* == NEWLINE || t.* == CARRIAGE_RETURN {
            total_size += "data: ".count + (t - start) + 1;

            if t.* == CARRIAGE_RETURN && t + 1 < max_t && (t + 1).* == NEWLINE t += 1;

            start = t + 1;
        }

        t += 1;
    }

    if start < max_t total_size += "data: ".count + (max_t - start) + 1;

    return total_size;
}

append_to :: inline (buffer: *[..] u8, s: string) {
    array_add(buffer, ..s.([] u8));
}

append_sanitized :: inline (buffer: *[..] u8, s: string) {
    t     := s.data;
    max_t := t + s.count;
    start := t;

    while t < max_t {
        if t.* == NEWLINE || t.* == CARRIAGE_RETURN {
            if t > start {
                slice: string;
                slice.data = start;
                slice.count = t - start;
                append_to(buffer, slice);
            }

            start = t + 1;
        }

        t += 1;
    }

    if start < max_t {
        slice: string;
        slice.data = start;
        slice.count = max_t - start;
        append_to(buffer, slice);
    }
}

NEWLINE         :: 10;
CARRIAGE_RETURN :: 13;