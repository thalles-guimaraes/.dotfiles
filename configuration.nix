# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running `nixos-help`).

{ config, pkgs, ... }:

let
  # ---------------------------------------------------------------------------
  # Botões da mesa MX002 → teclas
  # ---------------------------------------------------------------------------
  #
  # Número de cada botão (pela etiqueta impressa na mesa):
  #
  #   E = 9      B = 12
  #   CTRL- = 7  CTRL+ = 8
  #   [ = 6      ] = 13
  #   rolar p/ baixo = 4   TAB = 0
  #   rolar p/ cima  = 5   SPACE = 1
  #   CTRL = 3             ALT = 2
  #
  # Nomes das teclas: KEY_A ... KEY_Z, KEY_1 ... KEY_0, KEY_SPACE, KEY_TAB,
  # KEY_ENTER, KEY_ESC, KEY_DELETE, KEY_MINUS, KEY_EQUAL,
  # KEY_LEFTCTRL, KEY_LEFTSHIFT, KEY_LEFTALT ...
  # Lista vazia [ ] = botão desativado.
  mx002Buttons = {
    "9"  = [ "KEY_P" ];                                 # 1º (E)      → Lápis
    "12" = [ "KEY_E" ];                                 # 2º (B)      → Seleção
    "7"  = [ "KEY_V" ];                                 # 3º (CTRL-)  → Borracha
    "8"  = [ "KEY_SPACE" ];                             # 4º (CTRL+)  → Segurar = mover a tela
    "6"  = [ "KEY_LEFTCTRL" "KEY_KPMINUS" ];            # 5º ([)      → Ctrl - (zoom out)
    "13" = [ "KEY_LEFTCTRL" "KEY_KPPLUS" ];             # 6º (])      → Ctrl + (zoom in)
    "4"  = [ "KEY_SCROLLDOWN" ];                        # rolar p/ baixo (padrão)
    "5"  = [ "KEY_SCROLLUP" ];                          # rolar p/ cima  (padrão)
    "0"  = [ "KEY_TAB" ];                               # TAB            (padrão)
    "1"  = [ "KEY_SPACE" ];                             # SPACE          (padrão)
    "3"  = [ "KEY_LEFTCTRL" ];                          # CTRL           (padrão)
    "2"  = [ "KEY_LEFTALT" ];                           # ALT            (padrão)
  };

  # Botões da caneta → teclas
  # Os dois ("4" e "6") precisam estar sempre aqui, senão o driver trava.
  # Aceita só teclas de teclado (KEY_...), que são enviadas pelo teclado virtual.
  mx002PenButtons = {
    "4" = [ "KEY_E" ];
    "6" = [ "KEY_P" ];
  };

  # Gera os trechos em Rust a partir das tabelas acima
  keysToRust = keys: "vec![${builtins.concatStringsSep ", " (map (k: "Key::${k}") keys)}]";

  mx002Overrides = builtins.concatStringsSep "\n" (map (id:
    "            (${id}, ${keysToRust mx002Buttons.${id}}),"
  ) (builtins.attrNames mx002Buttons));

  mx002PenMap = builtins.concatStringsSep ", " (map (id:
    "(${id}, ${keysToRust mx002PenButtons.${id}})"
  ) (builtins.attrNames mx002PenButtons));

  mx002PenKeys = builtins.concatStringsSep ", "
    (map (k: "Key::${k}") (builtins.concatLists (builtins.attrValues mx002PenButtons)));

  # Driver da mesa digitalizadora Multilaser MX002
  # https://github.com/marvinbelfort/mx002_linux_driver
  mx002 = pkgs.rustPlatform.buildRustPackage rec {
    pname = "mx002";
    version = "0-unstable-2025-03-11";

    src = pkgs.fetchFromGitHub {
      owner = "marvinbelfort";
      repo = "mx002_linux_driver";
      rev = "a8d6a2e1b63384351eb509d83c1ea9a529696207";
      hash = "sha256-HZkXBBe5+uzcLLpmSfIFPYJSsLU6G9xdqN7Q8tJgmQ4=";
    };

    # Aplica os botões personalizados por cima dos padrões do driver.
    # Os botões da caneta deixam de ser cliques da caneta (BTN_STYLUS) e passam
    # a enviar teclas pelo teclado virtual (a caneta não consegue enviar teclas).
    postPatch = ''
      substituteInPlace src/virtual_device.rs \
        --replace-fail "(13, vec![Key::KEY_RIGHTBRACE])," "(13, vec![Key::KEY_RIGHTBRACE]),
      ${mx002Overrides}" \
        --replace-fail "[(4, vec![Key::BTN_STYLUS]), (6, vec![Key::BTN_STYLUS2])]" "[${mx002PenMap}]" \
        --replace-fail "for key in tablet_emitted_keys {" "for key in tablet_emitted_keys.iter().chain([${mx002PenKeys}].iter()) {" \
        --replace-fail "for key in pen_emitted_keys {" "let _ = pen_emitted_keys; for key in &[Key::BTN_STYLUS, Key::BTN_STYLUS2] {"

      sed -i '/fn raw_pen_buttons_to_pen_key_events/,$ s/self\.virtual_pen$/self.virtual_keyboard/' src/virtual_device.rs
    '';

    cargoLock.lockFile = "${src}/Cargo.lock";

    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.libusb1 ];
  };

  # Script para reiniciar a mesa sem reiniciar o PC (usado no atalho do Hyprland)
  # Roda com: sudo /run/current-system/sw/bin/reset-mesa
  reset-mesa = pkgs.writeShellScriptBin "reset-mesa" ''
    ${pkgs.usbutils}/bin/usbreset 08f2:6811
    ${pkgs.kmod}/bin/modprobe -r hid_uclogic
    ${pkgs.kmod}/bin/modprobe hid_uclogic
    ${config.systemd.package}/bin/systemctl restart mx002.service
  '';
in
{

  # ---------------------------------------------------------------------------
  # Bootloader
  # ---------------------------------------------------------------------------

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;


  # ---------------------------------------------------------------------------
  # Módulos do kernel
  # ---------------------------------------------------------------------------

  # Webcam virtual (câmera do celular via scrcpy)
  boot.extraModulePackages = with config.boot.kernelPackages; [ v4l2loopback ];
  boot.kernelModules = [ "v4l2loopback" ];

  # Opções dos módulos:
  #   v4l2loopback → webcam virtual
  #   rtw88_*      → desativa a economia de energia do Wi-Fi (RTL8821CE),
  #                  que derrubava a conexão com o PC parado
  boot.extraModprobeConfig = ''
    options v4l2loopback devices=1 video_nr=9 card_label="Camera do celular" exclusive_caps=1
    options rtw88_pci disable_aspm=y
    options rtw88_core disable_lps_deep=y
  '';


  # ---------------------------------------------------------------------------
  # Rede
  # ---------------------------------------------------------------------------

  networking.networkmanager.enable = true;

  # Evita quedas do Wi-Fi quando o PC fica parado
  networking.networkmanager.wifi.powersave = false;


  # ---------------------------------------------------------------------------
  # Localização / Idioma
  # ---------------------------------------------------------------------------

  time.timeZone = "America/Sao_Paulo";

  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "pt_BR.UTF-8";
    LC_IDENTIFICATION = "pt_BR.UTF-8";
    LC_MEASUREMENT = "pt_BR.UTF-8";
    LC_MONETARY = "pt_BR.UTF-8";
    LC_NAME = "pt_BR.UTF-8";
    LC_NUMERIC = "pt_BR.UTF-8";
    LC_PAPER = "pt_BR.UTF-8";
    LC_TELEPHONE = "pt_BR.UTF-8";
    LC_TIME = "pt_BR.UTF-8";
  };


  # ---------------------------------------------------------------------------
  # Mesa digitalizadora Multilaser MX002
  # ---------------------------------------------------------------------------

  # Suporte aos dispositivos virtuais de entrada
  hardware.uinput.enable = true;

  # Detectar a mesa MX002 ao conectar
  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="08f2", ATTR{idProduct}=="6811", TAG+="systemd", ENV{SYSTEMD_ALIAS}="/dev/mx002", ENV{SYSTEMD_WANTS}+="mx002.service"
  '';

  # Driver da mesa (compilado pelo próprio NixOS, definido no "let" lá em cima)
  systemd.services.mx002 = {
    description = "Multilaser MX002 Tablet Driver";

    bindsTo = [ "dev-mx002.device" ];
    after = [ "dev-mx002.device" ];

    serviceConfig = {
      Type = "simple";
      ExecStart = "${mx002}/bin/mx002";
      Restart = "on-failure";
      RestartSec = "2s";
    };
  };


  # ---------------------------------------------------------------------------
  # Teclado
  # ---------------------------------------------------------------------------

  services.xserver.xkb = {
    layout = "br";
    variant = "";
  };

  console = {
    keyMap = "br-abnt2";

    colors = [
      "303446"
      "e78284"
      "a6d189"
      "e5c890"
      "8caaee"
      "ca9ee6"
      "81c8be"
      "c6d0f5"
      "626880"
      "ea999c"
      "a6d189"
      "e5c890"
      "8caaee"
      "f4b8e4"
      "99d1db"
      "ffffff"
    ];
  };


  # ---------------------------------------------------------------------------
  # Usuário
  # ---------------------------------------------------------------------------

  users.users."thallesnote" = {
    isNormalUser = true;
    description = "thallesnote";

    extraGroups = [
      "networkmanager"
      "wheel"
      "dialout"
    ];

    packages = with pkgs; [ ];
  };


  # ---------------------------------------------------------------------------
  # Pacotes proprietários
  # ---------------------------------------------------------------------------

  nixpkgs.config.allowUnfree = true;


  # ---------------------------------------------------------------------------
  # Memória / Swap
  # ---------------------------------------------------------------------------

  zramSwap = {
    enable = true;
    memoryPercent = 100;
    priority = 100;
  };

  swapDevices = [
    {
      device = "/var/lib/swapfile";
      size = 16 * 1024; # 16 GiB, valor em MiB
      priority = 10;
    }
  ];

  systemd.oomd = {
    enable = true;
    enableRootSlice = true;
    enableUserSlices = true;
  };


  # ---------------------------------------------------------------------------
  # Greetd / TuiGreet
  # ---------------------------------------------------------------------------

  services.greetd = {
    enable = true;

    settings = {
      default_session = {
        command = ''
          ${pkgs.tuigreet}/bin/tuigreet \
            --time \
            --remember \
            --remember-session \
            --cmd 'start-hyprland --' \
            --theme 'border=magenta;text=white;prompt=magenta;time=blue;action=magenta;button=magenta;container=black;input=white;title=magenta;greet=magenta;'
        '';

        user = "greeter";
      };
    };
  };


  # ---------------------------------------------------------------------------
  # Bluetooth
  # ---------------------------------------------------------------------------

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  services.blueman.enable = true;


  # ---------------------------------------------------------------------------
  # Segurança / Polkit
  # ---------------------------------------------------------------------------

  security.polkit.enable = true;

  # Permite rodar o reset da mesa sem senha (necessário para o atalho)
  security.sudo.extraRules = [{
    users = [ "thallesnote" ];
    commands = [{
      command = "/run/current-system/sw/bin/reset-mesa";
      options = [ "NOPASSWD" ];
    }];
  }];


  # ---------------------------------------------------------------------------
  # Steam
  # ---------------------------------------------------------------------------

  programs.steam.enable = true;
  programs.nix-ld.enable = true;


  # ---------------------------------------------------------------------------
  # Thunar
  # ---------------------------------------------------------------------------

  programs.thunar = {
    enable = true;

    plugins = with pkgs.xfce; [
      thunar-archive-plugin
    ];
  };

  # O módulo do Thunar já habilita xfconf automaticamente.
  # Estou mantendo explícito porque você já o utilizava para integração visual.
  programs.xfconf.enable = true;

  services.gvfs.enable = true;
  services.tumbler.enable = true;


  # ---------------------------------------------------------------------------
  # Thunar / Xfce - Terminal padrão
  # ---------------------------------------------------------------------------
  #
  # O "Open Terminal Here" do Thunar usa o conceito de
  # TerminalEmulator do Xfce.
  #
  # Esse arquivo equivale ao:
  #
  #   /etc/xdg/xfce4/helpers.rc
  #
  # e define Alacritty como terminal padrão para todos os usuários
  # que não sobrescreverem essa configuração em ~/.config/xfce4/helpers.rc.
  #

  environment.etc."xdg/xfce4/helpers.rc".text = ''
    TerminalEmulator=alacritty
  '';


  # Os helpers do Xfce, incluindo alacritty.desktop, ficam em:
  #
  #   share/xfce4/helpers/
  #
  # Como não estamos instalando o desktop Xfce completo, precisamos
  # explicitamente expor esse diretório no ambiente do sistema.
  #
  environment.pathsToLink = [
    "/share/xfce4"
  ];


  # ---------------------------------------------------------------------------
  # Shell
  # ---------------------------------------------------------------------------

  programs.fish.enable = true;

  users.users.thallesnote.shell = pkgs.fish;


  # ---------------------------------------------------------------------------
  # Hyprland
  # ---------------------------------------------------------------------------

  programs.hyprland.enable = true;
  programs.hyprlock.enable = true;


  # ---------------------------------------------------------------------------
  # Fonts
  # ---------------------------------------------------------------------------

  fonts.packages = with pkgs; [
    fira-code
    jetbrains-mono
    d2coding
    font-awesome
    nerd-fonts.jetbrains-mono
  ];


  # ---------------------------------------------------------------------------
  # Pacotes instalados no sistema
  # ---------------------------------------------------------------------------

  environment.systemPackages = with pkgs; [

    # -------------------------------------------------------------------------
    # Hyprland
    # -------------------------------------------------------------------------

    hyprpaper
    hypridle
    libnotify
    wl-clipboard
    cliphist
    grim
    slurp
    hyprpolkitagent
    networkmanagerapplet
    swayosd
    heroic
    claude-code


    # -------------------------------------------------------------------------
    # Celular (scrcpy: tela, microfone e câmera)
    # -------------------------------------------------------------------------

    scrcpy
    android-tools
    pulseaudio   # fornece o pactl (funciona junto com o PipeWire)
    pavucontrol
    rnote


    # -------------------------------------------------------------------------
    # Thunar / Xfce
    # -------------------------------------------------------------------------

    # Fornece o comando:
    #
    #   exo-open
    #
    xfce4-exo

    # Fornece os helpers do Xfce, incluindo:
    #
    #   share/xfce4/helpers/alacritty.desktop
    #
    xfce4-settings

    # Instalamos Alacritty também no sistema porque agora ele é
    # o TerminalEmulator padrão global.
    alacritty


    # -------------------------------------------------------------------------
    # Apps gerais
    # -------------------------------------------------------------------------

    anki
    spotify
    obsidian
    qbittorrent
    xdg-utils
    eog
    mpv
    gnome-calculator
    file-roller
    btop
    hydralauncher
    kdePackages.okular
    gthumb
    onlyoffice-desktopeditors
    krita


    # -------------------------------------------------------------------------
    # Outros
    # -------------------------------------------------------------------------

    google-chrome
    iw
    vim
    wget
    python3
    python3Packages.pyserial
    baobab
    gparted
    telegram-desktop
    usbutils     # lsusb, usbreset
    reset-mesa   # script de reset da mesa (definido no "let" lá em cima)
  ];


  # ---------------------------------------------------------------------------
  # SwayOSD / Udev
  # ---------------------------------------------------------------------------

  services.udev.packages = [
    pkgs.swayosd
  ];


  # ---------------------------------------------------------------------------
  # SSH
  # ---------------------------------------------------------------------------

  # services.openssh.enable = true;


  # ---------------------------------------------------------------------------
  # Firewall
  # ---------------------------------------------------------------------------

  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # networking.firewall.enable = false;


  # ---------------------------------------------------------------------------
  # NixOS State Version
  # ---------------------------------------------------------------------------

  system.stateVersion = "26.05";


  # ---------------------------------------------------------------------------
  # Nix / Flakes
  # ---------------------------------------------------------------------------

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];


  # ---------------------------------------------------------------------------
  # Garbage Collector
  # ---------------------------------------------------------------------------

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };

}