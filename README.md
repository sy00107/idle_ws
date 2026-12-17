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

## 학습 데이터와 모델

### Stage 1 · DINOv2 특징 증류를 이용한 영상 학습

팀은 고정 RGB 카메라로 작업대 장면 502개를 수집하고 장면 단위로 학습 351개, 검증 75개, 테스트 76개를 분리했습니다. HSV 윤곽과 최소 외접 사각형에서 블록의 중심과 방향에 대한 의사 라벨을 생성했습니다. 사전학습된 DINOv2 교사 모델의 패치 특징을 물체 윤곽별로 평균 풀링하고 파일로 캐시했습니다. 기본 설정은 ViT-S/14 reg의 384차원 특징을 사용하며, Stage 4에 연결한 학습 구성은 ViT-B/14의 768차원 특징을 사용합니다. [데이터와 학습 설정](data/TRAINING.md) · [DINO 특징 캐싱](src/ml/stage1/cache_dino.py)

학생 모델은 ResNet18과 DETR 계열 디코더로 각 장면을 객체 슬롯에 표현합니다. Hungarian 매칭으로 라벨과 슬롯을 대응시키고 존재 여부, 중심 좌표, yaw 및 교사의 특징 벡터를 함께 학습합니다. DINO 증류에 쓰이는 출력 헤드는 학습에 사용하며, 실기에서는 학습된 슬롯 모델로 장면을 추론합니다. Stage 2의 ColorNet은 각 슬롯 주변 64×64 패치에서 빨강·초록·파랑 블록과 바구니를 구분하도록 학습합니다. [슬롯 모델 학습](src/ml/stage1/train.py) · [ColorNet 학습](src/ml/stage2/train_color_net.py)

### 음성 인식과 한국어 명령 파서

음성 경로에서 사전학습된 Whisper Small이 한국어 발화를 전사합니다. 공개된 실행 코드는 `faster-whisper`와 작업 도메인 초기 프롬프트를 사용합니다. 팀의 기존 프로젝트 문서는 음성·언어 모듈 개발에 **Qwen 파인튜닝**이 포함됐다고 기록합니다. 이 스냅샷으로 확인 가능한 범위는 Whisper와 Qwen의 추론, 명령 정규화 및 구조 검증입니다. Whisper 자체의 별도 파인튜닝 여부, Qwen 파인튜닝의 데이터와 설정은 공개 코드에서 확인할 수 없습니다. [음성 및 파서 구현](src/stt/stt.py) · [팀 프로젝트의 학습 기여 기록](https://github.com/lee-robot-lab/idle_ws/blob/aef01c67388fda842b3c0a935fec2113d186c042/README.md#contributions-by-role)

Qwen 파서는 한국어 문장을 작업 종류, 직접 지정한 물체 및 목적지, 공간 관계 질의가 들어 있는 JSON으로 변환합니다. 예를 들어 “제일 오른쪽 블록을 바구니에 넣어줘”는 `pick_place` 동작, `rightmost` 대상 질의, `basket` 목적지로 구조화됩니다. 이 질의는 장면 인식 결과와 결합되며, 오케스트레이터는 선택된 물체와 목적지의 좌표·yaw를 계산해 ROS 2 `PickPlaceCommand`를 발행합니다. [의미 명령 JSON 스키마](src/stt/semantic_command_schema.json) · [ROS 2 명령 정의](src/msgs/msg/PickPlaceCommand.msg)

### Stage 4 · 공간 관계 질의를 실제 물체에 연결하는 학습

Stage 4의 학습 입력은 구조화된 공간 관계 질의와 영상에서 얻은 객체 슬롯입니다. 작업대 좌표의 기하 규칙으로 질의별 정답 객체를 생성하고, Stage 1 및 ColorNet을 고정한 상태에서 **RelationScorer**를 학습합니다. 관계 종류, 참조 물체, 작업 단계로 구성한 질의 토큰이 교차 어텐션으로 슬롯 특징, 색상 확률, 작업대 좌표와 yaw를 가진 후보 토큰을 비교합니다. 모델은 슬롯별 점수를 출력하며 정답 슬롯에 대한 교차 엔트로피로 학습합니다. 지원하는 관계는 좌우·전후, 최근접·최원거리, 좌우 끝의 여덟 가지입니다. [관계 라벨 생성](src/ml/stage4/build_labels.py) · [RelationScorer 학습](src/ml/stage4/train.py)

팀 실험 문서에 기록된 Stage 4 정확도는 검증 장면에서 기하 규칙으로 생성한 질의 기준 **94.2%**입니다. 음성 전사 정확도와 실기 파지·배치 성공률은 별도 평가 항목입니다. [Stage 4 평가 기록](https://github.com/lee-robot-lab/idle_ws/blob/aef01c67388fda842b3c0a935fec2113d186c042/src/ml/README.md#stage-4--relationscorer)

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
