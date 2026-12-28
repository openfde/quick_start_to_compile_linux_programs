#!/bin/bash

set -e

if [ -z $REPO_HOST_NAME ];then
	REPO_HOST_NAME=gitee.com
fi
myname=`whoami`

# root 下直接执行命令，非 root 下才真正调用 sudo
function sudo() {
	if [ "$myname" = "root" ];then
		"$@"
	else
		command sudo "$@"
	fi
}

# make 子进程不会继承 shell 函数，放一个 sudo 包装脚本到 PATH 最前面，
# 这样所有子 makefile 里的 sudo 在 root 下都会直接执行命令
REAL_SUDO=$(type -P sudo)
SUDO_SHIM_DIR=$(mktemp -d)
cat > "$SUDO_SHIM_DIR/sudo" <<EOF
#!/bin/sh
if [ "\$(id -u)" -eq 0 ];then
	exec "\$@"
fi
exec "$REAL_SUDO" "\$@"
EOF
chmod +x "$SUDO_SHIM_DIR/sudo"
export PATH="$SUDO_SHIM_DIR:$PATH"
trap 'rm -rf "$SUDO_SHIM_DIR"' EXIT
if [ -n  "$1" ];then
    case "$1" in 
        ver=*)
            basever="${1#ver=}"
            #basever equal like 17 
            ;;
        *)
            tag=$1
            ;;
    esac
fi

preurl=https://$REPO_HOST_NAME/openfde

function isUpdated() {
	LOCAL=$(git log $1 -n 1 --pretty=format:"%H")
	git fetch
	REMOTE=$(git log remotes/origin/$1 -n 1 --pretty=format:"%H")

	if [ "$LOCAL" = "$REMOTE" ]; then
	    	echo "Up-to-date"
	else
	    	echo "Need updated"
	fi
}

#libglibutil
echo -e "************************ Installing libglibuitl ************************"
recompile=0
if [  ! -e libglibutil ];then
	sudo apt install git make gcc python3 pkg-config libglib2.0-dev  -y
	git clone https://$REPO_HOST_NAME/openfde/libglibutil.git
	recompile=1
else
	cd libglibutil
	result=`isUpdated master`
	echo -e "************************ libglibutil is $result ************************"
	if [ "$result" == "Need updated" ];then
		recompile=1
		git pull
	fi
	cd - 1>/dev/null
fi
if [ $recompile -eq 1 ];then
	recompile=0
	cd libglibutil
	make
	sudo make install-dev
	sudo make install
	cd - 1>/dev/null
fi

#libgbinder
echo -e "\n\n\n ******************Installing libgbinder****************************"
if [  ! -e libgbinder ];then
	git clone https://$REPO_HOST_NAME/openfde/libgbinder.git
	recompile=1
else
	cd libgbinder
	result=`isUpdated master`
	echo -e "************************ libgbinder is $result ************************"
	if [ "$result" == "Need updated" ];then
		recompile=1
		git pull
	fi
	cd - 1>/dev/null
fi
if [ $recompile -eq 1 ];then
       recompile=0
       cd libgbinder
       make
       sudo make install-dev
       cd - 1>/dev/null
fi

#gbinder-python
echo -e "\n\n\n ******************Installing gbinder-python****************************"
# Python 3.11+（Debian 12 上 distutils 被 setuptools 接管、3.12+ 已无内置 distutils）
# 统一按 setuptools/wheel 方式安装，需要 setuptools 和 Python 头文件
if python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null; then
       if ! dpkg -s python3-setuptools >/dev/null 2>&1 || ! dpkg -s python3-dev >/dev/null 2>&1 ||
          ! dpkg -s python3-pip >/dev/null 2>&1 || ! dpkg -s python3-wheel >/dev/null 2>&1;then
               sudo apt install python3-setuptools python3-dev python3-pip python3-wheel -y
       fi
fi
if [  ! -e gbinder-python ];then
       sudo apt install python3-pip cython3 lxc curl ca-certificates -y
       git clone https://$REPO_HOST_NAME/openfde/gbinder-python.git
       recompile=1
else
       cd gbinder-python
       result=`isUpdated master`
       echo -e "************************ gbinder-python is $result ************************"
       if [ "$result" == "Need updated" ];then
               recompile=1
               git pull
       fi
       cd - 1>/dev/null
fi
if [ $recompile -eq 1 ];then
       recompile=0
       cd gbinder-python
       if python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null &&
          grep -q "from distutils.core import" setup.py;then
               sed -i "s/from distutils.core import/from setuptools import/" setup.py
       fi
       sudo python3 setup.py build_ext --inplace --cython
       # Python 3.11+ 上 setup.py install 会装成 .egg 目录（Debian 12 的 setuptools 接管
       # distutils、Ubuntu 26.04 的 Python 3.14 无 distutils），.so 埋在 egg 子目录且不在
       # sys.path，tar 打包释放后 import gbinder 失败。用 pip 以 wheel 方式安装，
       # .so 直接落到 purelib 顶层，import gbinder 可直接用。
       if python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null; then
               # 清理历史 setup.py install 留下的 .egg，避免 mkdeb.sh 的 find 收集到 egg 内的 .so
               sudo find /usr/local/lib /usr/lib -maxdepth 4 -type d -name "gbinder_python*.egg" -exec rm -rf {} + 2>/dev/null || true
               sudo env PIP_BREAK_SYSTEM_PACKAGES=1 pip3 install --force-reinstall --no-build-isolation .
       else
               sudo python3 setup.py install
       fi
       sudo python3 setup.py sdist --cython
       cd - 1>/dev/null
fi

if [  ! -e /etc/lsb-release ];then
	source /etc/os-release
	if [ "$ID" = "debian" ];then
		DISTRIB_ID="Debian"
	fi
else
	source /etc/lsb-release
fi

#waydroid
echo  -e "\n\n\n ******************Installing waydroid ****************************"
if [ -n "$basever" ];then
	waydroid_branch="fde_$basever"
else
	waydroid_branch="fde_14"
fi
if [  ! -e waydroid_waydroid ];then
	sudo apt install python3-pip python3-pyinotify -y
	mkdir -p /etc/udev/rules.d
	git clone $preurl/waydroid_waydroid.git
	recompile=1
else
	cd waydroid_waydroid
	if [ -n "$basever" ];then
		set +e
		git checkout -B "$waydroid_branch" "origin/$waydroid_branch"
		set -e
		recompile=1
	fi
	result=`isUpdated "$waydroid_branch"` 
	echo -e "************************ waydroid is $result ************************"
	if [ "$result" == "Need updated" ];then
		recompile=1
		git pull 
	fi
	cd - 1>/dev/null
fi
if [ $recompile -eq 1 ];then
	recompile=0
	cd waydroid_waydroid
	if [ -n "$basever" ];then
		set +e
		git checkout -B "$waydroid_branch" "origin/$waydroid_branch"
		set -e
	fi
	if [ -n "$tag" ];then
		set +e
		git tag --list |grep $tag 
		if [ $? = 0 ];then
			git checkout $tag
		fi
		set -e
	fi
	sudo make install
	cd - 1>/dev/null
fi

#fde_renderer the daemon of emugl on host linux
if [ "$DISTRIB_ID" = "Ubuntu" -a "$DISTRIB_CODENAME" = "resolute" ] || [ "$basever" = "17" ] ;then
    echo -e "\n\n\n************************ not to Install fde_emugl ************************"
else
    echo -e "\n\n\n************************ Installing fde_emugl ************************"
    if [ ! -e "fde_emugl" ];then
        git clone $preurl/fde_emugl
        sudo apt install -y libboost-dev liblz4-dev cmake ninja-build libgl1-mesa-dev libunwind-dev libpciaccess-dev libxcb-dri3-dev libdrm-dev uuid-dev
        cd fde_emugl 
        recompile=1
        if [ "$DISTRIB_ID" = "Ubuntu" -a "$DISTRIB_CODENAME" = "noble" ] ;then
            git checkout ubuntu24.04
        fi
        cd - 1>/dev/null
    else
        cd fde_emugl
        tarbranch="main"
        if  [ "$DISTRIB_ID" = "Ubuntu" ] ;then
            if [ "$DISTRIB_CODENAME" = "noble" ];then
                if [ "$branch" != "ubuntu24.04" ];then
                    git checkout ubuntu24.04
                    tarbranch="ubuntu24.04"
                fi
            fi
        fi
        result=`isUpdated $tarbranch`
        echo -e "************************ fde_emugl is $result ************************"
        if [ "$result" == "Need updated" ];then
            recompile=1
            git pull 
        fi
        cd - 1>/dev/null
    fi
    if [ $recompile -eq 1 ];then
        recompile=0
        cd fde_emugl
        cmake -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_BUILD_TYPE=Release -G Ninja -B build/
        cmake --build build/
        sudo cmake --install build/
        cd - 1>/dev/null
    fi
fi

#golang1.23.12
mkdir ~/gopath -p 
export GOPATH=~/gopath 
export GOROOT=~/go
if [ -e "/usr/bin/go" ];then
	goversion=`go version |awk -F " " '{print $3}'`
else
	goversion="0"
fi
if [ "$goversion" != "go1.23.12" ];then
	echo  -e "\n\n\n ******************installing go ****************************"
	sudo apt install wget -y
	GO_ARCHIVE=~/go1.23.12.linux-arm64.tar.gz
	if [ ! -e "$GO_ARCHIVE" ];then
		wget https://mirrors.aliyun.com/golang/go1.23.12.linux-arm64.tar.gz -O "$GO_ARCHIVE"
	fi
	cd ~
	rm -rf ~/go
	# Ubuntu 26.04 的 GNU tar 回移了 CVE-2025-45582 修复，解压走 openat2，
	# 在内核 <5.6 或被 seccomp 拦截的环境会报 ENOSYS；这种系统改用 Python tarfile
	if { [ "$DISTRIB_ID" = "Ubuntu" ] || [ "$ID" = "ubuntu" ]; } &&
	   { [ "$DISTRIB_RELEASE" = "26.04" ] || [ "$DISTRIB_RELEASE" = "2604" ] || [ "$VERSION_ID" = "26.04" ]; };then
		python3 -m tarfile -e ~/go1.23.12.linux-arm64.tar.gz "$HOME"
	else
		tar -xf ~/go1.23.12.linux-arm64.tar.gz
	fi
	sudo cp -a go/bin/* /usr/bin/
	sudo rm -rf /usr/local/go && sudo cp -a go /usr/local
	sudo sed -i "/GOPATH/d" ~/.bashrc
	sudo sed -i "/GOROOT/d" ~/.bashrc
	echo "export GOPATH=~/gopath" |sudo tee -a  ~/.bashrc
	echo "export GOROOT=~/go" | sudo tee -a  ~/.bashrc
	cd -
fi
go env -w GOPROXY=https://goproxy.cn,direct
#fde_fs
echo -e "\n\n\n ******************Building fde_fs****************************"
if [ ! -e fde_fs ];then
	sudo apt install  libfuse-dev fuse3 -y
	git clone $preurl/fde_fs.git
	recompile=1
else
	cd fde_fs
	result=`isUpdated master` 
	echo -e "************************ fde_fs is $result ************************"
	if [ "$result" == "Need updated" ];then
		recompile=1
		git pull 
	fi
	cd - 1>/dev/null
fi
if [ $recompile -eq 1 ];then
	recompile=0
	cd fde_fs
	make
	sudo make install
	cd - 1>/dev/null 
fi


#mutter
#uos and deepin doesn't support mutter
if  [ "$DISTRIB_ID" = "Ubuntu" ] ;then 
	echo -e "\n\n\n ******************building mutter****************************"
	if [ ! -e mutter ];then
		git clone $preurl/mutter.git
		recompile=1
		sudo apt install -y meson libgraphene-1.0-dev libgtk-3-dev gsettings-desktop-schemas-dev gnome-settings-daemon-dev libjson-glib-dev libgnome-desktop-3-dev libxkbcommon-x11-dev libx11-xcb-dev libxcb-randr0-dev libxcb-res0-dev libcanberra-dev libgudev-1.0-dev libinput-dev libstartup-notification0-dev sysprof xwayland gnome-settings-daemon libxkbfile-dev intltool libgbm-dev 
		cd mutter
			if [ "$DISTRIB_CODENAME" = "jammy" ];then
				sudo apt install -y libgbm-dev  desktop-file-utils
				git checkout 42.9_ubuntu
			elif [ "$DISTRIB_CODENAME" = "noble" ];then
				sudo apt install -y libeis-dev libei-dev libcolord-gtk4-dev libgnome-desktop-4-dev gobject-introspection python3-dbusmock 
				git checkout 46.2_ubuntu
			elif [ "$DISTRIB_CODENAME" = "resolute" ];then
				sudo apt install -y libeis-dev  libei-dev libcolord-gtk4-dev libgnome-desktop-4-dev libdisplay-info-dev systemd-dev gobject-introspection libumockdev-dev python3-dbusmock  python3-argcomplete python3-docutils libdrm-dev libpipewire-0.3-dev xcvt
				git checkout 50.1
			fi
		cd -  1>/dev/null
	else
		cd mutter
		if  [ "$DISTRIB_ID" = "Ubuntu" ] ;then
			if [ "$DISTRIB_CODENAME" = "jammy" ];then
				if [ "$branch" != "42.9_ubuntu" ];then
					git checkout 42.9_ubuntu
				fi
				tarbranch="42.9_ubuntu"
			elif [ "$DISTRIB_CODENAME" = "noble" ];then
				if [ "$branch" != "46.2_ubuntu" ];then
					git checkout 46.2_ubuntu
				fi
				tarbranch="46.2_ubuntu"
			elif [ "$DISTRIB_CODENAME" = "resolute" ];then
				if [ "$branch" != "50.1" ];then
					git checkout 50.1
				fi
			fi
		fi
		result=`isUpdated "$tarbranch"`
		echo "************************ mutter  is $result ************************"
		if [ "$result" == "Need updated" ];then
			recompile=1
			git pull 
		fi
		cd - 1>/dev/null
	fi
	if [ $recompile -eq 1 ];then
		cd mutter
		recompile=0
		if  [ "$DISTRIB_ID" = "uos" ] ;then
			./autogen.sh
			make -j $(nproc)
			sudo make install
		else
			mkdir -p build
			meson setup build -Dprofiler=false
			ninja -C build -j $(nproc)
			sudo ninja -C build install && sudo ldconfig
		fi
		cd - 1>/dev/null 
	fi
fi

#fde_ctrl
echo -e "\n\n\n ******************Building fde_ctrl****************************"
if [  ! -e fde_ctrl ];then
	if  [ "$DISTRIB_ID" == "Kylin" ] ;then
		sudo mkdir -p /lib/systemd/system-sleep/openfde
		sudo mkdir -p /usr/share/lightdm/lightdm.conf.d 
		sudo mkdir -p /usr/share/ukui-greeter/images/badges 
	fi
	git clone $preurl/fde_ctrl.git
	if [ "$DISTRIB_ID" != "Deepin" ];then
		sudo apt install -y mutter
	fi
	sudo apt install ddcutil libx11-dev  -y
	recompile=1
else
	cd fde_ctrl
	result=`isUpdated "main"`
	echo "************************ fde_ctrl  is $result ************************"
	if [ "$result" == "Need updated" ];then
		recompile=1
		git pull 
	fi
	cd - 1>/dev/null
fi

if [ $recompile -eq 1 ];then
	recompile=0
	cd fde_ctrl
	make build
	sudo make install
	cd - 1>/dev/null
fi


#fde_navi
if { [ "$DISTRIB_ID" == "Kylin" ] && [ "$DISTRIB_RELEASE" == "V10" ];  } || [ "$DISTRIB_ID" == "uos" ];then
	echo -e "\n\n\n ******************Building fde_navi****************************"
	if [  ! -e fde_navi ];then
		git clone $preurl/fde_navi.git
		sudo apt install -y qt5-qmake wmctrl qt5-default qtbase5-dev g++
		recompile=1
	else
		cd fde_navi
		result=`isUpdated "master"`
		echo "************************ fde_navi  is $result ************************"
		if [ "$result" == "Need updated" ];then
			recompile=1
			git pull 
		fi
		cd - 1>/dev/null
	fi
	if [ $recompile -eq 1 ];then
		recompile=0
		cd fde_navi
		qmake
		make
		sudo cp -a fde_navi /usr/bin/
		cd - 1>/dev/null
	fi
fi

