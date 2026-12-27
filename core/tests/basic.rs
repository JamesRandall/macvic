//! Making programs from text, against the ROM doing it.

use vic_core::basic;
use vic_core::machine::Vic;

fn machine() -> Vic {
    let mut c = Vic::new(include_bytes!("../../resources/roms/vic.rom")).unwrap();
    c.run(3_000_000, false);
    c
}
fn type_in(c: &mut Vic, t: &str) {
    c.bus.type_text(t);
    while c.bus.is_typing() {
        c.run(c.bus.now + 20_000, false);
    }
    c.run(c.bus.now + 500_000, false);
}

const PROGRAM: &str = r###"10 rem a remark: with "things" in
20 a=1:b%=10:c$="hello":d=1.5:e=1e10:f=-.25
30 print a;b%,c$:?a:print"x"
40 if a=1 then 60:goto 30
50 on a gosub 100,110:go to 20
60 data 1,2,"a:b",for:read x,y,z$
70 def fna(x)=x*2+a:print fna(3)
80 fori=1to10step2:nexti:return
90 forx=atob:ifxorythen30
100 print left$(c$,2)+mid$(c$,2)+chr$(65)
110 poke 36879,0:sys 64802:wait 1,2
120 dim a(1,2),n$(3):a(1,2)=not a and 5 or 6
130 open 1,8,15,"i":print#1,"x":input#1,a$:get#1,b$:close1
140 t=ti:t$=ti$:s=st:p=~
150 x=int(rnd(1)*6)+sqr(2)^3/4:y=peek(1)
160 printtab(5)"a"spc(3)"b":restore
170 load"x",8:save"y":verify:list:clr:cmd 1
"###;

#[test]
fn tokenises_like_the_rom() {
    let mut c = machine();
    type_in(&mut c, PROGRAM);
    let ours = basic::tokenise(PROGRAM, 0x1001).unwrap();
    let rom = &c.bus.ram[0x1001..0x1001 + ours.len() + 40];
    let (a, b) = (basic::list(&ours), basic::list(rom));
    for (x, y) in a.iter().zip(&b) {
        assert_eq!((x.number, &x.text), (y.number, &y.text));
    }
    assert_eq!(a.len(), b.len());
    assert_eq!(&rom[..ours.len()], &ours[..]);
    assert_eq!(basic::length(rom), ours.len());
    // And back to text, which makes the same again.
    let text = basic::text(&ours);
    assert!(text.contains("60 DATA 1,2,\"a:b\",for:READ x,y,z$"), "{text}");
    assert_eq!(basic::tokenise(&text, 0x1001).unwrap(), ours);
}

#[test]
fn characters_with_names() {
    let p = basic::tokenise("10 PRINT \"{clr}{3 down}Hi{$a6}\"\n20 REM", 0x1001).unwrap();
    assert_eq!(&p[4..15], [0x99, b' ', b'"', 0x93, 0x11, 0x11, 0x11, 0xC8, 0x49, 0xA6, b'"']);
    assert_eq!(basic::text(&p), "10 PRINT \"{clr}{down}{down}{down}Hi{$a6}\"\n20 REM\n");
    // All in capitals, it's as the screen shows it.
    assert_eq!(&basic::tokenise("10 PRINT \"HI\"", 0x1001).unwrap()[4..], [0x99, b' ', b'"', 0x48, 0x49, b'"', 0, 0, 0]);
    // Which can't be told from shifted letters with nothing else about, so those are spelt out.
    let p = [0x0A, 0x10, 10, 0, 0x99, b'"', 0xC8, b'"', 0, 0, 0];
    assert_eq!(basic::text(&p), "10 PRINT\"{$c8}\"\n");
    assert!(basic::tokenise("PRINT", 0x1001).is_err() && basic::tokenise("10 PRINT \"{nothing}\"", 0x1001).is_err() && basic::tokenise("64000 END", 0x1001).is_err());
}

#[test]
fn variables_and_arithmetic() {
    let mut c = machine();
    type_in(&mut c, "a=1.5:b%=-3:c$=\"hi\"+\"!\"\ndim d(1,2):d(1,1)=7:z=1/3:big=2^40\nsmall=1/1000:t=sin(1)*sin(1)+cos(1)*cos(1)\n");
    let v = basic::variables(&c.bus.ram);
    let get = |n: &str| v.iter().find(|v| v.name == n).unwrap_or_else(|| panic!("no {n}")).value.clone();
    assert_eq!((get("a"), get("b%"), get("c$"), get("z")), ("1.5".into(), "-3".into(), "\"hi!\"".into(), ".333333333".into()));
    assert_eq!((get("bi"), get("sm"), get("t")), ("1.09951163E+12".into(), "1E-03".into(), "1".into()));
    assert_eq!(get("d(1,2)"), "0, 0, 0, 7, 0, 0");
}

#[test]
fn get_waits_for_a_key() {
    let mut c = machine();
    type_in(&mut c, "10 geta$:ifa$=\"\"then10\n20 poke 2,asc(a$)\nrun\n");
    c.run(c.bus.now + 1_000_000, false);
    c.bus.type_text("k");
    c.run(c.bus.now + 1_000_000, false);
    assert_eq!(c.bus.ram[2], b'K');
}
