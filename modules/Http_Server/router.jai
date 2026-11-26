init :: (router: *Http_Router) {
    allocator := Allocator.{ proc = flat_pool_allocator_proc, data = *router.flat_pool };
    push_allocator(allocator);

    remember_allocators(router);
    remember_allocators(*router.get);
    remember_allocators(*router.head);
    remember_allocators(*router.post);
    remember_allocators(*router.put);
    remember_allocators(*router.delete);
    remember_allocators(*router.connect);
    remember_allocators(*router.options);
    remember_allocators(*router.trace);
    remember_allocators(*router.patch);
    remember_allocators(*router.web_socket);
}

http_router_handle_request :: (server: *Http_Server, router: *Http_Router, request: Http_Request) -> handled: bool, Http_Response {
    handled, response := handle_web_socket_request(server, router, request);
    if handled return true, response;

    routes: [] Http_Route;

    if #complete request.method == {
        case .GET;     routes = router.get;
        case .HEAD;    routes = router.head;
        case .POST;    routes = router.post;
        case .PUT;     routes = router.put;
        case .DELETE;  routes = router.delete;
        case .CONNECT; routes = router.connect;
        case .OPTIONS; routes = router.options;
        case .TRACE;   routes = router.trace;
        case .PATCH;   routes = router.patch;
    }

    route := match_route(routes, request.uri);
    if route != null {
        response := route.handler(request);
        return true, response;
    }

    return false, .{};
}

fini :: (router: *Http_Router) {
    fini(*router.flat_pool);
}

get     :: #bake_arguments add_route(method = .GET);
head    :: #bake_arguments add_route(method = .HEAD);
post    :: #bake_arguments add_route(method = .POST);
put     :: #bake_arguments add_route(method = .PUT);
delete  :: #bake_arguments add_route(method = .DELETE);
connect :: #bake_arguments add_route(method = .CONNECT);
options :: #bake_arguments add_route(method = .OPTIONS);
trace   :: #bake_arguments add_route(method = .TRACE);
patch   :: #bake_arguments add_route(method = .PATCH);

web_socket :: (router: *Http_Router, path: string, handler: Web_Socket_Upgrade_Handler) {
    array_add(*router.web_socket, .{ path = path, handler = handler });
}

add_route :: (router: *Http_Router, method: Http_Method, path: string, handler: Http_Route_Handler) {
    if #complete method == {
        case .GET;     array_add(*router.get,     .{ path = path, handler = handler });
        case .HEAD;    array_add(*router.head,    .{ path = path, handler = handler });
        case .POST;    array_add(*router.post,    .{ path = path, handler = handler });
        case .PUT;     array_add(*router.put,     .{ path = path, handler = handler });
        case .DELETE;  array_add(*router.delete,  .{ path = path, handler = handler });
        case .CONNECT; array_add(*router.connect, .{ path = path, handler = handler });
        case .OPTIONS; array_add(*router.options, .{ path = path, handler = handler });
        case .TRACE;   array_add(*router.trace,   .{ path = path, handler = handler });
        case .PATCH;   array_add(*router.patch,   .{ path = path, handler = handler });
    }
}

Http_Router :: struct {
    get:     [..] Http_Route;
    head:    [..] Http_Route;
    post:    [..] Http_Route;
    put:     [..] Http_Route;
    delete:  [..] Http_Route;
    connect: [..] Http_Route;
    options: [..] Http_Route;
    trace:   [..] Http_Route;
    patch:   [..] Http_Route;

    web_socket: [..] Http_Web_Socket_Route;

    allocator: Allocator;
    flat_pool: Flat_Pool;
}

Http_Route_Handler         :: #type (request: Http_Request) -> Http_Response;
Web_Socket_Upgrade_Handler :: #type (server: *Http_Server, request: Http_Request) -> accepted: bool;

#scope_module

Http_Route :: struct {
    path:    string;
    handler: Http_Route_Handler;
}

Http_Web_Socket_Route :: struct {
    path:    string;
    handler: Web_Socket_Upgrade_Handler;
}

#scope_file

handle_web_socket_request :: (server: *Http_Server, router: *Http_Router, request: Http_Request) -> handled: bool, Http_Response {
    if request.method != .GET return false, .{};

    _, upgrade := get_header(request.headers, "Upgrade");
    if !equal_nocase(upgrade, "websocket") return false, .{};

    web_socket_route := match_route(router.web_socket, request.uri);
    if web_socket_route == null return false, .{};

    ok := web_socket_route.handler(server, request);
    if !ok return true, bad_request(request);

    return true, .{};
}

match_route :: (routes: [] $T, uri: string) -> *T {
    glob_route: *T;
    best_glob_match_count := -1;

    for * routes {
        if it.path == uri return it;

        if !ends_with(it.path, "*") continue;

        prefix_length := it.path.count - 1;
        if prefix_length <= best_glob_match_count || uri.count < prefix_length continue;

        path := slice(it.path, 0, prefix_length);
        if !starts_with(uri, path) continue;

        glob_route = it;
        best_glob_match_count = prefix_length;
    }

    return glob_route;
}