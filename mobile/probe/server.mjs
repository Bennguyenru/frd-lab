// Answers like the database does for functions that return nothing: 204, no body.
import http from 'node:http';
http.createServer((q,s)=>{const c={'access-control-allow-origin':'*','access-control-allow-headers':'*, content-type, x-probe','access-control-allow-methods':'*, POST, DELETE'};
  if(q.method==='OPTIONS'){s.writeHead(200,{...c,'content-length':0});return s.end()}
  s.writeHead(204,{...c,'content-range':'*/*'});s.end()}).listen(9204);
