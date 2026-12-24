package main
import("encoding/base64";"os";"os/exec";"testing";"path/filepath";"strings";"net/netip";"encoding/json")
func TestLinks(t *testing.T){
 v:="vless://11111111-1111-4111-8111-111111111111@example.org:443?"
 for _,s:=range []string{"socks5://example.org:8080","https://example.org:443","trojan://fake@example.org:443",v+"security=tls&type=ws&path=%2Fa&host=example.org",v+"type=xhttp&security=tls&mode=auto&path=%2Fx",v+"security=reality&flow=xtls-rprx-vision&pbk="+base64.RawURLEncoding.EncodeToString([]byte(strings.Repeat("a",32)))+"&sid=abcdef12&sni=example.org"}{
 p,e:=parse(s);if e!=nil{t.Fatal(e)}
 if core:=os.Getenv("TEST_SHOES");core!=""{
 path:=filepath.Join(t.TempDir(),"test.yaml")
 os.WriteFile(path,[]byte("- address: 127.0.0.1:39188\n  protocol: {type: socks}\n"+rules("test",p)),0600)
 if b,e:=exec.Command(core,"check",path).CombinedOutput();e!=nil{t.Fatalf("%s %s",p.Kind,b)}
 }
 }
 for _,raw:=range []string{v+"type=grpc",v+"security=tls&allowInsecure=1",v+"security=none&security=tls","socks5://bad:0","vless://a@example.org:80",v+"security=tls&sni=%0D"}{if _,e:=parse(raw);e==nil{t.Fatal("accepted invalid link")}}
 for _,ip:=range []string{"127.0.0.1","::1","10.0.0.1","169.254.169.254","::ffff:192.168.1.1","fc00::1"}{if public(netip.MustParseAddr(ip)){t.Fatal(ip)}}
}
func TestCatalog(t *testing.T){
 t.Setenv("SK_PREFIX",t.TempDir());os.MkdirAll(configPath(""),0700)
 raw:="socks5://demo:fake@example.org:8080#Demo"
 list,e:=decodeList(base64.StdEncoding.EncodeToString([]byte(raw+"\n"+raw)))
 if e!=nil||len(list)!=1{t.Fatal(e)}
 c:=catalog{Servers:[]serverEntry{{"a","s",raw,"alias"},{"b","",raw,"manual"}}}
 if c.replace("s",nil,"a")==nil||len(c.Servers)!=2{t.Fatal("lost active")}
 if c.replace("s",list,"a")!=nil||c.Servers[1].Label!="alias"||c.Servers[0].Label!="manual"{t.Fatal("label lost")}
 if save(c)!=nil{t.Fatal("save")}
 b,_:=json.Marshal(c.view("a"));if strings.Contains(string(b),"fake"){t.Fatal("secret leaked")}
 _,e=mutate(change{Action:"select",ID:"a"},func(cmd string)(string,error){return "",os.Rename(configPath("next.rules"),configPath("active.rules"))})
 _,id,_:=readCatalog();if e!=nil||id!="a"{t.Fatal(e)}
}
