from setuptools import find_packages, setup

package_name = 'wauv_sim_ros'

setup(
    name=package_name,
    version='0.0.0',
    packages=find_packages(exclude=['test']),
    data_files=[
        ('share/ament_index/resource_index/packages', ['resource/' + package_name]),
        ('share/' + package_name, ['package.xml']),
    ],
    install_requires=['setuptools'],
    zip_safe=True,
    maintainer='Wisconsin AUV',
    maintainer_email='noreply@example.com',
    description="ZED-style odometry and /clock from the portable sim's pose stream",
    license='MIT',
    entry_points={
        'console_scripts': [
            'sim_odometry = wauv_sim_ros.sim_odometry:main',
        ],
    },
)
