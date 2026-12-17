# iDLE | 자연어 기반 6축 로봇 조작

iDLE은 한국어 텍스트 또는 음성 명령과 고정 RGB 카메라의 단일 프레임을 바탕으로, 6축 로봇 암과 그리퍼가 작업대 위의 물체를 집어 옮기는 연구용 ROS 2 워크스페이스입니다. 대표 작업은 색상이나 공간 관계로 지정한 블록을 바구니에 넣거나 다른 블록 위에 쌓는 것입니다. 자연어 해석과 물체 선택은 상위 모듈에서 수행하고, 실기에서는 선택된 물체의 위치와 방향을 역기구학 및 궤적 제어 입력으로 사용합니다.

## 처리 흐름

```mermaid
flowchart LR
    A["한국어 텍스트 / 음성"] --> B["Whisper ASR / Qwen 작업 파싱"]
    C["고정 RGB 카메라"] --> D["객체 슬롯 · 색상 · 자세 추정"]
    B --> E["참조 물체 선택 및 목적지 결정"]
    D --> E
    E --> F["PickPlaceCommand"]
    F --> G["작업 FSM"]
    G --> H["IK · 궤적 계획"]
    H --> I["관절 제어 · SocketCAN"]
    G --> I
```

1. **명령 해석.** 텍스트를 직접 받거나 Whisper 계열 ASR로 음성을 변환합니다. Qwen2.5-3B-Instruct 기반 파서는 조작 대상, 목적지, 공간 관계를 구조화된 작업 계획으로 출력합니다. [음성 및 파서 코드](src/stt/)
2. **객체 인식 및 좌표 변환.** 1280×720 영상에서 작업 영역을 잘라 416×288로 변환합니다. Stage 1은 ResNet18과 DETR 계열 디코더로 객체 슬롯별 존재 여부, 중심, yaw 및 특징을 추정하고, Stage 2는 슬롯 주변의 영상 패치로 블록 색상과 바구니를 분류합니다. 평면 호모그래피를 이용해 작업 좌표계의 위치와 방향을 계산합니다. [비전 모델](src/ml/)
3. **언어와 장면의 연결.** Stage 4 오케스트레이터가 색상 및 좌우·거리 등 관계 표현을 장면의 후보 객체에 대응시켜 pick과 place 목표를 구성합니다. 목표는 `msgs/msg/PickPlaceCommand`로 `/pickplace/command`에 전달합니다. [오케스트레이터](src/ml/stage4/vision_task_orchestrator.py) · [메시지 정의](src/msgs/msg/PickPlaceCommand.msg)
4. **작업 실행.** `task_fsm_node`가 접근 → 파지 위치로 하강 → 그리퍼 닫기 → 들어 올리기 → 이송 → 배치 → 그리퍼 열기 → 후퇴 → 홈 복귀를 조율합니다. `plan_compute_node`는 EE 목표에 대한 IK와 충돌 검사 및 관절 궤적 계산을 수행합니다. `plan_node`가 궤적을 250 Hz 제어 루프에서 실행하며, 중력 보상과 관절 PD 명령을 CAN 브리지로 전달합니다. 브리지는 1 Mbit/s SocketCAN으로 관절 6축과 그리퍼에 명령을 보내고 상태를 수신합니다. [제어 노드](src/phy/) · [CAN 브리지](src/can_interface/)

## 실행 순서

환경은 Ubuntu 22.04, ROS 2 Humble과 Python 3.10을 기준으로 합니다. 제어 계층은 Pinocchio와 로봇 URDF를 사용합니다. 자연어 경로에는 [비전 의존성](src/ml/requirements.txt), [음성·언어 의존성](src/stt/requirements.txt), 카메라와 `checkpoints/stage4/best.pt`가 필요합니다. 체크포인트는 Git에서 제외됩니다. 학습 구성은 [학습 문서](data/TRAINING.md)를 참고하세요.

1. **빌드.** 워크스페이스 루트에서 실행합니다.

   ```bash
   source /opt/ros/humble/setup.bash
   colcon build --symlink-install --packages-select msgs sim idle_common can_interface phy idle_launch
   source install/setup.bash
   ```
2. **비전 확인.** `CAMERA_DEVICE=1 bash scripts/real_vision_overlay.sh`로 ROS 작업 명령 발행 없이 모델 입력, 인식 오버레이와 장면 JSON을 확인합니다. 카메라 번호와 작업 평면 보정은 실험 장치에 맞춰야 합니다.
3. **실기 기동.** [실기 체크리스트](BRINGUP_CHECKLIST.md)에 따라 CAN을 설정한 뒤, 별도 터미널에서 `ros2 run can_interface can_bridge_node`와 `ros2 launch idle_launch pick_place_control.launch.py task_presets_yaml_path:="$PWD/param/tuned/task_presets.yaml"`를 실행합니다. 각 터미널에 빌드한 워크스페이스 환경을 적용합니다. 모터 전원이 인가된 상태에서 브리지를 시작하면 로봇이 홈 방향으로 움직입니다.
4. **작업 투입.** FSM 준비 후 `CAMERA_DEVICE=1 bash scripts/real_text_task.sh '파란 블록을 바구니에 넣어줘'` 또는 `CAMERA_DEVICE=1 bash scripts/real_voice_task.sh`를 실행합니다. 좌표를 직접 전달해 제어 계층을 확인하는 절차는 [실기 Pick-and-Place 문서](RUN_PICKPLACE.md)에 있습니다.

## 저장소 구성

| 경로 | 역할 |
|---|---|
| [`src/stt`](src/stt/) | 음성 인식과 한국어 작업 파싱 |
| [`src/ml`](src/ml/) | 슬롯 기반 인식, 색상 분류, 관계 그라운딩, 장면 추론 |
| [`src/phy`](src/phy/) · [`src/msgs`](src/msgs/) | 작업 FSM, IK, 궤적 실행, 그리퍼 제어, ROS 2 메시지 |
| [`src/can_interface`](src/can_interface/) · [`motor`](motor/) | 실기 모터 통신과 모니터링 |
| [`param`](param/) | 모터 제어 게인, 작업 높이, 홈 자세 등 운용 파라미터 |
| [`src/sim`](src/sim/) · [`src/idle_launch`](src/idle_launch/) | 로봇 모델, MuJoCo 및 ROS 2 실행 구성 |

현재 자연어 작업은 고정 카메라와 보정된 작업 평면을 가정합니다. 카메라 프레임은 작업 목표를 생성할 때 사용하며, 이후의 궤적 추종은 관절 피드백을 사용합니다. 따라서 영상에서 추정한 자세의 정확도와 실기에서의 파지·배치 성공률은 별도의 평가 항목입니다. [자연어 기반 MuJoCo 실험](docs/sim_natural_language_task_demo.md) · [제어 설계 노트](docs/pick_place_system_design.md)

## 라이선스

Apache-2.0
