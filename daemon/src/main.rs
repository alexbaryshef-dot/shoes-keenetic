use std::{
    env, fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    net::TcpStream,
    os::unix::{fs::PermissionsExt, net::{UnixListener, UnixStream}},
    path::PathBuf,
    process::{Child, Command, Stdio},
    thread::sleep, time::{Duration, Instant, SystemTime},
};
const SECOND: Duration = Duration::from_secs(1);
fn prefix() -> PathBuf {
    env::var_os("SK_PREFIX").map(PathBuf::from).unwrap_or_else(|| "/opt".into())
}
fn log(event: &str) -> io::Result<()> {
    if fs::metadata("events").map(|m| m.len()).unwrap_or(0) > 65536 {
        fs::rename("events", "events.old")?;
    }
    writeln!(OpenOptions::new().append(true).create(true).open("events")?,
        "{:?} {}", SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap_or_default().as_secs(), event)
}
fn config(port: u16) -> String {
    format!("- address: \"127.0.0.1:{port}\"\n  protocol:\n    type: socks\n")
}
fn core() -> Command {
    let mut cmd = Command::new(prefix().join("bin/shoes"));
    cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    cmd
}
fn ready(port: u16) -> bool {
    let Ok(mut s) = TcpStream::connect_timeout(&([127,0,0,1],port).into(), Duration::from_millis(100)) else {return false};
    let mut reply = [0;2];
    s.set_read_timeout(Some(Duration::from_millis(400))).is_ok()
        && s.write_all(&[5,1,0]).is_ok() && s.read_exact(&mut reply).is_ok() && reply == [5,0]
}
struct Service {
    child: Option<Child>,
    port: u16,
    wanted: bool,
    retry: Instant,
}
impl Service {
    fn stop(&mut self) -> io::Result<()> {
        if let Some(c) = &mut self.child {
            if c.try_wait()?.is_none() {
                Command::new("kill").args(["-TERM", &c.id().to_string()]).status().ok();
                for _ in 0..30 {
                    if c.try_wait()?.is_some() {break}
                    sleep(Duration::from_millis(100));
                }
                if c.try_wait()?.is_none() { c.kill()?; }
            }
            c.wait()?;
            self.child = None;
            log("stopped")?;
        }
        Ok(())
    }
    fn start(&mut self, port: u16) -> io::Result<()> {
        if self.child.is_some() && self.port == port { return Ok(()) }
        self.configure(port, "active.rules", true)
    }
    fn configure(&mut self, port: u16, name: &str, launch: bool) -> io::Result<()> {
        let path = prefix().join("etc/shoes-keenetic").join(name);
        let rules = match fs::read_to_string(path) {
            Ok(rules) => rules,
            Err(e) if name=="active.rules" && e.kind()==io::ErrorKind::NotFound => String::new(),
            Err(e) => return Err(e),
        };
        fs::write("candidate.yaml", config(port) + &rules)?;
        fs::set_permissions("candidate.yaml", fs::Permissions::from_mode(0o600))?;
        if !core().args(["check","candidate.yaml"]).status()?.success() {
            return Err(io::Error::other("invalid config"))
        }
        if !launch {return Ok(())}
        self.stop()?;
        let mut c = core().args(["--no-reload","candidate.yaml"]).spawn()?;
        for _ in 0..40 {
            sleep(Duration::from_millis(100));
            if c.try_wait()?.is_some() {break}
            if ready(port) && c.try_wait()?.is_none() {
                self.child = Some(c);
                self.port = port;
                log("SOCKS5 ready")?;
                return Ok(())
            }
        }
        let _ = c.kill();
        let _ = c.wait();
        Err(io::Error::other("listener unavailable"))
    }
    fn tick(&mut self) -> io::Result<()> {
        if let Some(c) = &mut self.child {
            if c.try_wait()?.is_some() {
                self.child = None;
                log("unexpected exit")?;
            }
        }
        if self.wanted && self.child.is_none() && Instant::now() >= self.retry {
            self.retry = Instant::now() + SECOND * 5;
            if self.start(self.port).is_err() {log("restart failed")?}
        }
        Ok(())
    }
    fn request(&mut self, req: &str) -> io::Result<String> {
        match req {
            "apply" => {
                let dir = prefix().join("etc/shoes-keenetic");
                let prev = self.child.as_ref().map(Child::id);
                let result = self.configure(self.port, "next.rules", self.wanted)
                    .and_then(|_| fs::rename(dir.join("next.rules"),dir.join("active.rules")));
                if let Err(e) = result {
                    if self.wanted && (self.child.is_none() || self.child.as_ref().map(Child::id) != prev) {
                        self.stop()?;
                        self.start(self.port)?;
                    }
                    log("rollback")?;
                    return Err(e)
                }
                log("profile applied")?;
            }
            "status" => return Ok(format!("running={} port={} pid={}", self.child.is_some(), self.port,
                self.child.as_ref().map(Child::id).unwrap_or(0))),
            "logs" => return fs::read_to_string("events"),
            "stop" | "shutdown" => { self.wanted = false; self.stop()?; }
            "start" | "restart" => {
                self.wanted = true;
                if req == "restart" { self.stop()?; }
                self.start(self.port)?;
            }
            _ => {
                let port = req.strip_prefix("port ").and_then(|v| v.parse::<u16>().ok())
                    .filter(|&v| v >= 1024 && v != 3636).ok_or(io::Error::other("bad request"))?;
                let old = self.port;
                let path = prefix().join("etc/shoes-keenetic");
                fs::write(path.join("port.new"),port.to_string())?;
                let result = if self.wanted {self.start(port)} else {Ok(())}
                    .and_then(|_| fs::rename(path.join("port.new"),path.join("port")));
                if let Err(e) = result {
                    self.port = old;
                    self.stop()?;
                    log("rollback")?;
                    if self.wanted {self.start(old)?}
                    return Err(e)
                }
                self.port = port;
            }
        }
        Ok("ok".into())
    }
}
impl Drop for Service {
    fn drop(&mut self) {let _ = self.stop();}
}
fn main() -> io::Result<()> {
    let req = env::args().skip(1).collect::<Vec<_>>().join(" ");
    let dir = prefix().join("var/shoes-keenetic");
    if req != "serve" {
        let mut s = UnixStream::connect(dir.join("control"))?;
        s.set_read_timeout(Some(SECOND*20))?;
        s.write_all(req.as_bytes())?;
        s.shutdown(std::net::Shutdown::Write)?;
        let mut reply = String::new();
        s.read_to_string(&mut reply)?;
        if reply.is_empty() || reply.starts_with("error") { return Err(io::Error::other(reply)) }
        println!("{reply}");
        return Ok(())
    }
    let conf = prefix().join("etc/shoes-keenetic");
    for d in [&conf,&dir] {
        fs::create_dir_all(d)?;
        fs::set_permissions(d,fs::Permissions::from_mode(0o700))?;
    }
    env::set_current_dir(dir)?;
    let lock = File::create("lock")?;
    lock.try_lock().map_err(io::Error::other)?;
    if fs::symlink_metadata("control").is_ok() {fs::remove_file("control")?}
    let listener = UnixListener::bind("control")?;
    listener.set_nonblocking(true)?;
    let port = match fs::read_to_string(conf.join("port")) {
        Ok(v) => v.trim().parse::<u16>().ok().filter(|&p|p>=1024 && p!=3636).ok_or(io::Error::other("invalid port"))?,
        Err(e) if e.kind()==io::ErrorKind::NotFound => 1080,
        Err(e) => return Err(e),
    };
    let mut service = Service { child: None, port, wanted: true, retry: Instant::now() };
    log("daemon started")?;
    loop {
        service.tick()?;
        let (mut s,_) = match listener.accept() {
            Ok(pair) => pair,
            Err(e) if e.kind()==io::ErrorKind::WouldBlock => {sleep(Duration::from_millis(200)); continue}
            Err(e) => return Err(e),
        };
        s.set_read_timeout(Some(SECOND))?;
        s.set_write_timeout(Some(SECOND))?;
        let mut cmd = String::new();
        if (&mut s).take(65).read_to_string(&mut cmd).is_err() || cmd.len()>64 {continue}
        let reply = service.request(&cmd).unwrap_or_else(|e|format!("error {e}"));
        let _ = s.write_all(reply.as_bytes());
        if cmd=="shutdown" {break}
    }
    fs::remove_file("control")
}
